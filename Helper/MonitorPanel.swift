import AppKit
import SwiftUI
import TidyPawsKit

/// What opens under the broom: how the Mac stands, with the pug, a tile for each of its storage, memory, battery,
/// processor, network, disk activity and devices, read every 2 seconds while it's open, and the next thing worth doing.
/// A tile opens its details beside the panel (`MonitorDetailView`). It only shows: its buttons open TidyPaws, quit an
/// app politely, eject a drive or run Apple's speed test. Nothing here removes, empties or cleans anything, which is
/// only ever done in TidyPaws' window once the person has confirmed it.
struct MonitorPanelView: View {
    let monitor: MonitorModel

    static let width: CGFloat = 392

    private var reading: MonitorReading { monitor.reading }
    private var settings: TidySettings { monitor.settings }
    private var history: MonitorHistory { monitor.history }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    notes
                    tiles
                    if settings.shows(.health) { NextStepCard(monitor: monitor) }
                    if PanelSection.allCases.allSatisfy({ !settings.shows($0) }) {
                        PanelNote("Every section is turned off. Choose which to show in Settings ▸ Menu Bar.")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .frame(maxHeight: monitor.scrollHeight)
            .fixedSize(horizontal: false, vertical: true)
            footer
        }
        .frame(width: Self.width)
        .background(PanelBackdrop())
        .environment(\.colorScheme, .dark)
        .tint(PanelLook.accent)
    }

    // MARK: Header and foot

    private var header: some View {
        let verdict = monitor.verdict
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if settings.shows(.health) {
                    Text("Mac Health")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PanelLook.secondary)
                    Text(verdict.health.title)
                        .font(PanelLook.figure(27))
                        .foregroundStyle(Self.color(verdict.health))
                        .accessibilityLabel("Mac Health: \(verdict.health.title)")
                    Text(verdict.reasons.isEmpty ? "Your Mac is in good shape"
                        : "\(Words.count(verdict.reasons.count, "thing")) worth a look")
                        .font(.system(size: 12.5))
                        .foregroundStyle(PanelLook.secondary)
                } else {
                    Text("TidyPaws").font(PanelLook.figure(27)).foregroundStyle(PanelLook.text)
                    Text("How your Mac is doing").font(.system(size: 12.5)).foregroundStyle(PanelLook.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            PugDisc(size: 70, busy: monitor.facts.work != nil)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button { monitor.onOpen("tidyup") } label: {
                HStack(spacing: 7) {
                    BroomMark(color: .white)
                    Text("Open TidyPaws")
                }
            }
            .buttonStyle(PanelPillStyle())
            Spacer()
            Button { monitor.onOpen("settings/menuBar") } label: { Image(systemName: "gearshape") }
                .buttonStyle(PanelSquareStyle())
                .help("Settings")
                .accessibilityLabel("Settings")
            Menu {
                Button("Check for Updates…") { monitor.onCheckForUpdates() }
                Button("About TidyPaws") { monitor.onAbout() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(PanelLook.text)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.16)))
            .help("More")
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.2))
        .overlay(alignment: .top) { Rectangle().fill(PanelLook.line).frame(height: 1) }
    }

    /// What's going on: a new version, a scan under way, or why something the panel was asked to do didn't happen.
    @ViewBuilder private var notes: some View {
        if let version = monitor.facts.updateAvailable {
            noteRow(symbol: "arrow.down.circle.fill", text: "TidyPaws \(version) is available", button: "Update…") {
                monitor.onOpen("update")
            }
        }
        if let work = monitor.facts.work {
            let doing = work.kind == .scanning ? "Scanning" : "Cleaning"
            noteRow(symbol: work.kind == .scanning ? "magnifyingglass" : "sparkles",
                    text: "\(doing) \(work.tool.title)… \(PanelText.bytes(work.bytes))", button: "Show") {
                monitor.onOpen("tidyup")
            }
        }
        if let problem = monitor.problem {
            noteRow(symbol: "exclamationmark.circle.fill", text: problem, color: PanelLook.caution, button: "OK") {
                monitor.clearProblem()
            }
        }
    }

    private func noteRow(symbol: String, text: String, color: Color = PanelLook.accent, button: String,
                         action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(color).accessibilityHidden(true)
            Text(text).font(.system(size: 12.5, weight: .medium)).foregroundStyle(PanelLook.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button(button, action: action).buttonStyle(PanelPillStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.24)))
    }

    // MARK: Tiles

    /// The tiles shown, in order: those turned off in Settings are left out, as are Battery on a Mac without one and
    /// Devices while none reports its battery.
    private var sections: [PanelSection] {
        [.storage, .memory, .battery, .processor, .network, .diskActivity, .deviceBatteries].filter { section in
            guard settings.shows(section) else { return false }
            switch section {
            case .battery: return reading.battery != nil
            case .deviceBatteries: return !reading.devices.isEmpty
            default: return true
            }
        }
    }

    @ViewBuilder private var tiles: some View {
        let list = sections
        if !list.isEmpty {
            VStack(spacing: 10) {
                ForEach(Array(stride(from: 0, to: list.count, by: 2)), id: \.self) { start in
                    HStack(spacing: 10) {
                        tile(list[start])
                        if start + 1 < list.count { tile(list[start + 1]) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private func tile(_ section: PanelSection) -> some View {
        let selected = monitor.detail == section
        let open = { monitor.toggleDetail(section) }
        switch section {
        case .storage:
            let startup = reading.storage?.startup
            let low = startup.map { $0.freeFraction < settings.alerts.lowSpaceFraction } ?? false
            PanelTile(symbol: "internaldrive.fill", palette: .blue, title: startup?.name ?? "Storage",
                      value: startup.map { "\(PanelText.bytes($0.usable)) available" } ?? "Reading…",
                      selected: selected, action: open) {
                if let startup {
                    PanelBar(parts: Self.storageParts(startup, low: low), whole: Double(startup.total))
                }
            }
        case .memory:
            let memory = reading.memory
            PanelTile(symbol: "memorychip.fill", palette: .violet, title: "Memory",
                      value: memory.map { "Pressure: \($0.pressure.title)" } ?? "Reading…",
                      valueColor: memory.map { $0.pressure > .normal ? PanelLook.caution : PanelLook.secondary }
                          ?? PanelLook.secondary,
                      selected: selected, action: open) {
                if let memory { PanelBar(parts: Self.memoryParts(memory), whole: Double(memory.total)) }
            }
        case .battery:
            if let battery = reading.battery {
                let low = battery.charge <= 20 && !battery.onPower
                PanelTile(symbol: Self.batterySymbol(battery), palette: .green, title: "Battery",
                          value: Self.batteryShort(battery), selected: selected, action: open) {
                    HStack(spacing: 8) {
                        PanelBar(parts: [ChartPart(value: Double(battery.charge),
                                                   color: low ? PanelLook.caution : PanelLook.teal)], whole: 100)
                        Text("\(battery.charge)%")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(low ? PanelLook.caution : PanelLook.text)
                    }
                }
            }
        case .processor:
            PanelTile(symbol: "cpu", palette: .amber, title: "Processor",
                      value: reading.cpu.map { "Load: \(PanelText.percent($0.usage))" } ?? "Reading…",
                      selected: selected, action: open) {
                HistoryChart(series: [.init(values: history.apps, color: PanelLook.teal),
                                      .init(values: history.system, color: PanelLook.sky)], stacked: true)
                    .frame(height: 24)
            }
        case .network:
            let connected = reading.network.map { $0.primary != nil } ?? true
            PanelTile(symbol: Self.networkSymbol(reading.networkName), palette: .teal,
                      title: connected ? reading.networkName ?? "Network" : "Network",
                      value: connected ? "↓ \(PanelText.rate(reading.network?.receiveRate))\n↑ \(PanelText.rate(reading.network?.sendRate))"
                          : "Not connected",
                      selected: selected, action: open) {
                HistoryChart(series: [.init(values: history.received, color: PanelLook.teal),
                                      .init(values: history.sent, color: PanelLook.sky)])
                    .frame(height: 24)
            }
        case .diskActivity:
            PanelTile(symbol: "arrow.up.arrow.down", palette: .coral, title: "Disk Activity",
                      value: "Read \(PanelText.rate(reading.disk?.readRate))\nWrite \(PanelText.rate(reading.disk?.writeRate))",
                      selected: selected, action: open) {
                HistoryChart(series: [.init(values: history.read, color: PanelLook.teal),
                                      .init(values: history.written, color: PanelLook.sky)])
                    .frame(height: 24)
            }
        case .deviceBatteries:
            let lowest = reading.devices.min { $0.percent < $1.percent }
            let low = lowest.map { $0.percent < settings.alerts.deviceBatteryPercent } ?? false
            PanelTile(symbol: lowest.map { Self.deviceSymbol($0.name) } ?? "keyboard", palette: .blue,
                      title: reading.devices.count == 1 ? lowest?.name ?? "Devices" : "Devices",
                      value: lowest.map { reading.devices.count == 1 ? "\($0.percent)% charged" : "Lowest: \($0.name), \($0.percent)%" }
                          ?? "",
                      valueColor: low ? PanelLook.caution : PanelLook.secondary, selected: selected, action: open) {
                if let lowest {
                    PanelBar(parts: [ChartPart(value: Double(lowest.percent), color: low ? PanelLook.caution : PanelLook.teal)],
                             whole: 100)
                }
            }
        case .health:
            EmptyView()
        }
    }

    // MARK: What the tiles and details share

    static func storageParts(_ volume: StorageSnapshot.Volume, low: Bool) -> [ChartPart] {
        let used = max(volume.total - volume.available - volume.purgeable, 0)
        return [ChartPart(value: Double(used), color: low ? PanelLook.alarm : PanelLook.teal),
                ChartPart(value: Double(volume.purgeable), color: PanelLook.mint)]
    }

    static func memoryParts(_ memory: MemorySnapshot) -> [ChartPart] {
        [ChartPart(value: Double(memory.app), color: PanelLook.teal),
         ChartPart(value: Double(memory.wired), color: PanelLook.mint),
         ChartPart(value: Double(memory.compressed), color: PanelLook.sky)]
    }

    /// What TidyPaws can help with, for a reason: a restart or a worn battery is the person's to see to.
    static func nextStep(_ reason: HealthReason) -> (title: String, page: String)? {
        switch reason.kind {
        case .lowSpace, .junk, .trash: ("Review in TidyPaws", "tidyup")
        case .scan: ("Scan in TidyPaws", "tidyup")
        case .updates: ("See Updates", "updates")
        case .unusedApps: ("See Apps", "applications")
        case .fullDiskAccess: ("Give Full Disk Access…", "settings")
        case .uptime, .battery: nil
        }
    }

    /// The first thing TidyPaws can help with, of the reasons.
    static func nextStep(_ reasons: [HealthReason]) -> (title: String, page: String)? {
        reasons.lazy.compactMap { nextStep($0) }.first
    }

    static func color(_ health: Health) -> Color {
        switch health {
        case .good: PanelLook.accent
        case .needsTidy: PanelLook.caution
        case .needsAttention: PanelLook.alarm
        }
    }

    static func color(_ pressure: MemoryPressure) -> Color {
        switch pressure {
        case .normal: PanelLook.accent
        case .warning: PanelLook.caution
        case .critical: PanelLook.alarm
        }
    }

    static func cores(_ cpu: CPUSnapshot) -> String {
        if let performance = cpu.performanceCores, let efficiency = cpu.efficiencyCores {
            return "\(cpu.logicalCores) cores: \(performance) performance, \(efficiency) efficiency"
        }
        return "\(cpu.logicalCores) cores"
    }

    static func networkSymbol(_ name: String?) -> String {
        switch name?.lowercased() ?? "" {
        case let name where name.contains("wi-fi"): "wifi"
        case let name where name.contains("ethernet") || name.contains("thunderbolt"): "cable.connector"
        default: "network"
        }
    }

    static func batterySymbol(_ battery: BatterySnapshot) -> String {
        if battery.isCharging { return "battery.100percent.bolt" }
        return switch battery.charge {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }

    /// The battery in a few words, for its tile.
    static func batteryShort(_ battery: BatterySnapshot) -> String {
        if battery.isCharging { return battery.minutesRemaining.map { "\(PanelText.briefMinutes($0)) to full" } ?? "Charging" }
        if battery.onPower { return battery.charge >= 95 ? "Charged" : "On power" }
        return battery.minutesRemaining.map { "\(PanelText.briefMinutes($0)) left" } ?? "On battery"
    }

    static func batteryState(_ battery: BatterySnapshot) -> String {
        if battery.isCharging {
            return battery.minutesRemaining.map { "Charging: \(PanelText.minutes($0)) until full." } ?? "Charging."
        }
        if battery.onPower { return battery.charge >= 95 ? "Charged, and on power." : "On power, and not charging now." }
        return battery.minutesRemaining.map { "On battery: about \(PanelText.minutes($0)) left." }
            ?? "On battery. macOS is working out how long it will last."
    }

    /// "Condition: Normal · 312 cycles · 91% of its first capacity", for the self-test.
    static func batteryCondition(_ battery: BatterySnapshot) -> String {
        var parts = ["Condition: \(battery.condition.title)"]
        if let cycles = battery.cycleCount { parts.append("\(cycles.formatted()) \(cycles == 1 ? "cycle" : "cycles")") }
        if let health = battery.health { parts.append("\(PanelText.percent(health)) of its first capacity") }
        return parts.joined(separator: " · ")
    }

    static func deviceSymbol(_ name: String) -> String {
        let name = name.lowercased()
        if name.contains("keyboard") { return "keyboard" }
        if name.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        if name.contains("mouse") { return "computermouse" }
        if name.contains("airpods") || name.contains("headphone") || name.contains("beats") { return "headphones" }
        if name.contains("controller") { return "gamecontroller" }
        if name.contains("pencil") { return "applepencil" }
        return "dot.radiowaves.left.and.right"
    }
}

/// One of the panel's tiles: its icon, name and figure, and a small chart. A click shows its details beside the panel,
/// or hides them again.
struct PanelTile<Graphic: View>: View {
    let symbol: String
    var palette = TilePalette.teal
    let title: String
    let value: String
    var valueColor = PanelLook.secondary
    /// A figure in the corner, such as a battery's charge.
    var badge: String?
    var badgeColor = PanelLook.text
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var graphic: Graphic
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    PanelIcon(symbol: symbol, palette: palette, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(PanelLook.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(value)
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(valueColor)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(badgeColor)
                    }
                }
                Spacer(minLength: 0)
                graphic
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .panelCard(raised: hovering || selected, ring: selected ? PanelLook.teal : nil)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(selected ? "Hide the details" : "Show more about \(title)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, value, badge].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(selected ? "Hides the details" : "Shows the details beside the panel")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The next thing worth doing, from the reasons behind Mac Health, one at a time: what it is, and the button that takes
/// you there in TidyPaws. With more than one, arrows step through them. With nothing to do, it isn't there.
struct NextStepCard: View {
    let monitor: MonitorModel
    @State private var index = 0

    var body: some View {
        let reasons = monitor.verdict.reasons
        if !reasons.isEmpty {
            let shown = reasons[min(index, reasons.count - 1)]
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("Next Step")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PanelLook.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if reasons.count > 1 { pager(count: reasons.count) }
                }
                HStack(alignment: .top, spacing: 14) {
                    PanelIcon(symbol: Self.symbol(shown), palette: shown.level == .needsAttention ? .coral : .amber,
                              size: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.title(shown))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PanelLook.text)
                        Text(shown.text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(PanelLook.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let next = MonitorPanelView.nextStep(shown) {
                            PawButton(next.title, look: .teal, compact: true) { monitor.onOpen(next.page) }
                                .padding(.top, 8)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelCard()
            }
            .onChange(of: reasons.map(\.kind)) { index = 0 }
        }
    }

    private func pager(count: Int) -> some View {
        HStack(spacing: 2) {
            Button { index = (index + count - 1) % count } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Previous")
            Text("\(min(index, count - 1) + 1) of \(count)")
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(PanelLook.secondary)
                .frame(minWidth: 40)
            Button { index = (index + 1) % count } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Next")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(PanelLook.text)
    }

    static func title(_ reason: HealthReason) -> String {
        switch reason.kind {
        case .lowSpace: "Make some room"
        case .fullDiskAccess: "Let TidyPaws look everywhere"
        case .battery: "Your battery needs servicing"
        case .junk: "Junk to clear out"
        case .trash: "The Trash is filling up"
        case .updates: "Updates are waiting"
        case .unusedApps: "Apps you don’t use"
        case .uptime: "Time for a restart"
        case .scan: "Time for a scan"
        }
    }

    static func symbol(_ reason: HealthReason) -> String {
        switch reason.kind {
        case .lowSpace: "internaldrive.fill"
        case .fullDiskAccess: "lock.fill"
        case .battery: "battery.25percent"
        case .junk: "sparkles"
        case .trash: "trash.fill"
        case .updates: "arrow.down.app.fill"
        case .unusedApps: "square.grid.2x2.fill"
        case .uptime: "arrow.clockwise"
        case .scan: "magnifyingglass"
        }
    }
}
