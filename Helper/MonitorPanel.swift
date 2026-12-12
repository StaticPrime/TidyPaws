import AppKit
import SwiftUI
import TidyPawsKit

/// What opens under the broom: how the Mac stands, and its storage, memory, processor, disk, network and batteries, read
/// every 2 seconds while it's open. It only shows. Its buttons open TidyPaws, quit an app politely, eject a drive or run
/// Apple's speed test; nothing here removes, empties or cleans anything, which is only ever done in TidyPaws' window
/// once the person has confirmed it.
struct MonitorPanelView: View {
    let monitor: MonitorModel

    static let width: CGFloat = 360

    private var reading: MonitorReading { monitor.reading }
    private var settings: TidySettings { monitor.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    notes
                    if settings.shows(.health) { health }
                    if settings.shows(.storage) { storage }
                    if settings.shows(.memory) { memory }
                    if settings.shows(.processor) { processor }
                    if settings.shows(.diskActivity) { diskActivity }
                    if settings.shows(.network) { network }
                    if settings.shows(.battery), let battery = reading.battery { self.battery(battery) }
                    if settings.shows(.deviceBatteries), !reading.devices.isEmpty { devices }
                    if PanelSection.allCases.allSatisfy({ !settings.shows($0) }) {
                        PanelNote("Every section is turned off. Choose which to show in Settings ▸ Menu Bar.")
                    }
                }
                .padding(12)
            }
            .frame(maxHeight: monitor.scrollHeight)
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            footer
        }
        .frame(width: Self.width)
        .floatingGlass()
        .tint(Theme.accentText)
    }

    // MARK: Header and foot

    private var header: some View {
        HStack(spacing: 7) {
            BroomMark()
            Text("TidyPaws").font(.panel(14, .bold)).foregroundStyle(Theme.textPrimary)
            Spacer()
            if settings.shows(.health) {
                StatusCapsule(title: monitor.verdict.health.title, color: Self.color(monitor.verdict.health))
                    .help("How your Mac stands, from what TidyPaws knows")
            }
        }
        .frame(minHeight: 22)
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            PanelButton(title: "Open TidyPaws", symbol: "macwindow") { monitor.onOpen("cleanup") }
            PanelButton(title: "Settings…", symbol: "gearshape") { monitor.onOpen("settings/menuBar") }
            Spacer()
            Menu {
                Button("Check for Updates…") { monitor.onCheckForUpdates() }
                Button("About TidyPaws") { monitor.onAbout() }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.panel(14))
                    .foregroundStyle(Theme.textSecondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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
                monitor.onOpen("cleanup")
            }
        }
        if let problem = monitor.problem {
            noteRow(symbol: "exclamationmark.circle.fill", text: problem, color: Theme.caution, button: "OK") {
                monitor.clearProblem()
            }
        }
    }

    private func noteRow(symbol: String, text: String, color: Color = Theme.accent, button: String,
                         action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.panel(14)).foregroundStyle(color).accessibilityHidden(true)
            Text(text).font(.panel(11.5, .medium)).foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button(button, action: action).controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.12)))
    }

    // MARK: Health

    private var health: some View {
        let verdict = monitor.verdict
        let color = Self.color(verdict.health)
        return PanelCard {
            // The verdict itself is in the header.
            PanelSectionTitle(symbol: Self.symbol(verdict.health), title: "Mac Health", symbolColor: color)
            if verdict.reasons.isEmpty {
                PanelNote("Nothing needs doing. There’s room on your startup disk, and nothing is waiting to be "
                    + "cleaned up or updated.")
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(verdict.reasons) { reason in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Circle().fill(Self.color(reason.level)).frame(width: 6, height: 6)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                                .accessibilityHidden(true)
                            Text(reason.text)
                                .font(.panel(11.5))
                                .foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if let next = Self.nextStep(verdict.reasons) {
                Button(next.title) { monitor.onOpen(next.page) }
                    .controlSize(.small)
            }
        }
    }

    /// What TidyPaws can help with first, of the reasons: a restart or a worn battery is the person's to see to.
    static func nextStep(_ reasons: [HealthReason]) -> (title: String, page: String)? {
        for reason in reasons {
            switch reason.kind {
            case .lowSpace, .junk, .trash: return ("Review in TidyPaws", "cleanup")
            case .scan: return ("Scan in TidyPaws", "cleanup")
            case .updates: return ("See Updates", "updates")
            case .unusedApps: return ("See Apps", "applications")
            case .fullDiskAccess: return ("Give Full Disk Access…", "settings")
            case .uptime, .battery: continue
            }
        }
        return nil
    }

    static func color(_ health: Health) -> Color {
        switch health {
        case .good: Theme.accentText
        case .needsTidy: Theme.caution
        case .needsAttention: Theme.alarm
        }
    }

    static func symbol(_ health: Health) -> String {
        switch health {
        case .good: "checkmark.seal.fill"
        case .needsTidy: "sparkles"
        case .needsAttention: "exclamationmark.triangle.fill"
        }
    }

    // MARK: Storage

    private var storage: some View {
        let startup = reading.storage?.startup
        return PanelCard {
            PanelSectionTitle(symbol: "internaldrive.fill", title: "Storage",
                              value: startup.map { "\(PanelText.bytes($0.usable)) available" },
                              valueColor: startup.map { lowSpace($0) ? Theme.alarm : Theme.textPrimary }
                                  ?? Theme.textPrimary)
            if let startup {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(startup.name).font(.panel(11.5, .medium)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                        Spacer(minLength: 6)
                        Text("\(PanelText.bytes(startup.total))").font(.panel(11).monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    }
                    let used = max(startup.total - startup.available - startup.purgeable, 0)
                    SegmentBar(parts: [.init(value: Double(used), color: lowSpace(startup) ? Theme.alarm : Theme.accent),
                                       .init(value: Double(startup.purgeable), color: Theme.accentSoft)],
                               whole: Double(startup.total))
                    // Purgeable is only ever "about": macOS doesn't say how much it would clear.
                    Legend(entries: [.init(color: lowSpace(startup) ? Theme.alarm : Theme.accent,
                                           text: "\(PanelText.bytes(used)) used")]
                        + (startup.purgeable >= 1_000_000 ? [.init(color: Theme.accentSoft,
                                                                   text: "about \(PanelText.bytes(startup.purgeable)) purgeable")] : [])
                        + [.init(color: Theme.track, text: "\(PanelText.bytes(startup.available)) free")])
                    .help("Purgeable is what macOS clears by itself when it needs the room, such as local Time Machine "
                        + "snapshots and copies of iCloud files. macOS doesn’t say exactly how much, so it’s an "
                        + "estimate.")
                }
            } else {
                PanelNote("Reading the startup disk…")
            }
            Divider()
            trash
            ForEach(reading.storage?.external ?? []) { drive in driveRow(drive) }
        }
    }

    private func lowSpace(_ volume: StorageSnapshot.Volume) -> Bool {
        volume.freeFraction < settings.alerts.lowSpaceFraction
    }

    /// The Trash, measured: TidyPaws never empties it from here, as nothing is removed without the window's
    /// confirmation. Review in TidyPaws opens Cleanup, where Trash Bins shows what's in it.
    private var trash: some View {
        let bytes = reading.trashBytes
        let over = bytes.map { $0 > settings.alerts.trashLimit } ?? false
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Image(systemName: bytes == 0 ? "trash" : "trash.fill")
                    .font(.panel(12))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text("Trash").font(.panel(11.5, .medium)).foregroundStyle(Theme.textPrimary)
                Text(bytes.map { $0 == 0 ? "Empty" : PanelText.bytes($0) } ?? "Not measured")
                    .font(.panel(11.5).monospacedDigit())
                    .foregroundStyle(over ? Theme.caution : Theme.textSecondary)
                Spacer(minLength: 6)
                Button("Review in TidyPaws") { monitor.onOpen("cleanup") }
                    .controlSize(.small)
                    .help("Open Cleanup, where Trash Bins shows what’s in the Trash before anything is emptied")
            }
            if bytes == nil {
                PanelNote("TidyPaws needs Full Disk Access to measure the Trash.")
            } else if over {
                PanelNote("That’s over the \(PanelText.bytes(settings.alerts.trashLimit)) you set in Settings.",
                          color: Theme.caution)
            }
        }
    }

    private func driveRow(_ drive: StorageSnapshot.Volume) -> some View {
        let full = !drive.isReadOnly && drive.freeFraction < settings.alerts.externalFullFraction
        let ejecting = monitor.ejecting.contains(drive.path)
        return HStack(spacing: 7) {
            Image(systemName: drive.isReadOnly ? "opticaldiscdrive.fill" : "externaldrive.fill")
                .font(.panel(12))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(drive.name).font(.panel(11.5, .medium)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(drive.isReadOnly ? "Read only" : "\(PanelText.bytes(drive.usable)) free of \(PanelText.bytes(drive.total))")
                        .font(.panel(11).monospacedDigit())
                        .foregroundStyle(full ? Theme.caution : Theme.textSecondary)
                        .lineLimit(1)
                }
                if !drive.isReadOnly {
                    SegmentBar(parts: [.init(value: Double(drive.total - drive.usable),
                                             color: full ? Theme.caution : Theme.accent)],
                               whole: Double(drive.total), height: 5)
                }
            }
            Button {
                monitor.eject(drive)
            } label: {
                if ejecting {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "eject.fill").font(.panel(11))
                }
            }
            .buttonStyle(.borderless)
            .frame(width: 20)
            .disabled(ejecting)
            .help("Eject “\(drive.name)”")
            .accessibilityLabel("Eject \(drive.name)")
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Memory

    private var memory: some View {
        let memory = reading.memory
        let pressure = memory?.pressure ?? .normal
        return PanelCard {
            PanelSectionTitle(symbol: "memorychip.fill", title: "Memory", value: memory.map { _ in pressure.title },
                              valueColor: Self.color(pressure))
            if let memory {
                SegmentBar(parts: [.init(value: Double(memory.app), color: Theme.accent),
                                   .init(value: Double(memory.wired), color: Theme.accentDeep),
                                   .init(value: Double(memory.compressed), color: Theme.accentSoft)],
                           whole: Double(memory.total))
                Legend(entries: [.init(color: Theme.accent, text: "Apps \(PanelText.memory(memory.app))"),
                                 .init(color: Theme.accentDeep, text: "Wired \(PanelText.memory(memory.wired))"),
                                 .init(color: Theme.accentSoft,
                                       text: "Compressed \(PanelText.memory(memory.compressed))")])
                .help("Apps: what apps are using. Wired: what macOS keeps for itself. Compressed: what macOS squeezed "
                    + "to make room.")
                PanelNote("\(PanelText.memory(memory.used)) used of \(PanelText.memory(memory.total))"
                    + (memory.swapUsed > 0 ? ", and \(PanelText.memory(memory.swapUsed)) moved out to the disk (swap)"
                        : ", with nothing moved out to the disk"))
                if pressure > .normal {
                    PanelNote(pressure == .critical
                        ? "macOS is very short of memory and may ask apps to give some back. Quitting apps you aren’t "
                            + "using helps."
                        : "macOS is working hard to find memory. Quitting apps you aren’t using gives some back.",
                        color: Self.color(pressure))
                }
                consumers(reading.topMemory) { PanelText.memory($0.memory) }
            } else {
                PanelNote("Reading memory…")
            }
        }
    }

    static func color(_ pressure: MemoryPressure) -> Color {
        switch pressure {
        case .normal: Theme.accentText
        case .warning: Theme.caution
        case .critical: Theme.alarm
        }
    }

    @ViewBuilder
    private func consumers(_ list: [MonitorReading.Consumer], value: @escaping (MonitorReading.Consumer) -> String)
        -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("USING THE MOST")
                    .font(.panel(9.5, .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(list) { consumer in ConsumerRow(consumer: consumer, value: value(consumer), monitor: monitor) }
            }
            .padding(.top, 2)
        }
    }

    // MARK: Processor

    private var processor: some View {
        let cpu = reading.cpu
        return PanelCard {
            PanelSectionTitle(symbol: "cpu", title: "Processor", value: cpu.map { PanelText.percent($0.usage) })
            if let cpu {
                SegmentBar(parts: [.init(value: cpu.user ?? 0, color: Theme.accent),
                                   .init(value: cpu.system ?? 0, color: Theme.accentDeep)], whole: 1)
                Legend(entries: [.init(color: Theme.accent, text: "Apps \(PanelText.percent(cpu.user))"),
                                 .init(color: Theme.accentDeep, text: "macOS \(PanelText.percent(cpu.system))")])
                PanelNote(Self.cores(cpu) + (cpu.uptime.map { ". Last restarted \(PanelText.duration($0)) ago." } ?? "."))
                consumers(reading.topCPU) { PanelText.percent($0.cpu) }
                    .help("Each app’s share of the whole processor, its helpers included")
            } else {
                PanelNote("Reading the processor…")
            }
        }
    }

    static func cores(_ cpu: CPUSnapshot) -> String {
        if let performance = cpu.performanceCores, let efficiency = cpu.efficiencyCores {
            return "\(cpu.logicalCores) cores: \(performance) performance, \(efficiency) efficiency"
        }
        return "\(cpu.logicalCores) cores"
    }

    // MARK: Disk activity and network

    private var diskActivity: some View {
        PanelCard {
            PanelSectionTitle(symbol: "arrow.up.arrow.down.circle.fill", title: "Disk Activity")
            HStack(spacing: 10) {
                PanelFigure(value: PanelText.rate(reading.disk?.readRate), caption: "Reading")
                PanelFigure(value: PanelText.rate(reading.disk?.writeRate), caption: "Writing")
            }
        }
    }

    private var network: some View {
        PanelCard {
            PanelSectionTitle(symbol: "network", title: "Network",
                              value: reading.network.map { $0.primary == nil ? "Not connected" : reading.networkName ?? "" },
                              valueColor: Theme.textSecondary)
            HStack(spacing: 10) {
                PanelFigure(value: PanelText.rate(reading.network?.receiveRate), caption: "Receiving")
                PanelFigure(value: PanelText.rate(reading.network?.sendRate), caption: "Sending")
            }
            if SpeedTest.isAvailable {
                Divider()
                speedTest
            }
        }
    }

    @ViewBuilder private var speedTest: some View {
        let test = monitor.speedTest
        switch test.state {
        case .idle:
            HStack(alignment: .center, spacing: 8) {
                PanelNote("Apple’s networkQuality measures your connection against Apple’s servers, in about 20 "
                    + "seconds.")
                Spacer(minLength: 4)
                Button("Test Speed") { test.run() }.controlSize(.small)
            }
        case .running:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                PanelNote("Testing your connection… This takes about 20 seconds.")
                Spacer(minLength: 0)
            }
        case let .done(result):
            HStack(alignment: .top, spacing: 10) {
                PanelFigure(value: result.download.map(SpeedTest.speed) ?? "–", caption: "Download speed")
                PanelFigure(value: result.upload.map(SpeedTest.speed) ?? "–", caption: "Upload speed")
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                PanelNote(result.responsiveness.map { "Responsiveness: \(Int($0.rounded()).formatted()) round trips a minute. "
                    + "Tested at \(result.finished.formatted(date: .omitted, time: .shortened))." }
                    ?? "Tested at \(result.finished.formatted(date: .omitted, time: .shortened)).")
                .help("Round trips a minute while the connection is busy: the more, the quicker it feels")
                Spacer(minLength: 4)
                Button("Test Again") { test.run() }.controlSize(.small)
            }
        case let .failed(reason):
            HStack(alignment: .center, spacing: 8) {
                PanelNote(reason, color: Theme.caution)
                Spacer(minLength: 4)
                Button("Try Again") { test.run() }.controlSize(.small)
            }
        }
    }

    // MARK: Batteries

    private func battery(_ battery: BatterySnapshot) -> some View {
        let low = battery.charge <= 20 && !battery.onPower
        return PanelCard {
            PanelSectionTitle(symbol: Self.batterySymbol(battery), title: "Battery", value: "\(battery.charge)%",
                              valueColor: low ? Theme.caution : Theme.textPrimary)
            SegmentBar(parts: [.init(value: Double(battery.charge), color: low ? Theme.caution : Theme.accent)],
                       whole: 100)
            PanelNote(Self.batteryState(battery))
            PanelNote(Self.batteryCondition(battery),
                      color: battery.condition == .serviceRecommended ? Theme.alarm : Theme.textSecondary)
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

    static func batteryState(_ battery: BatterySnapshot) -> String {
        if battery.isCharging {
            return battery.minutesRemaining.map { "Charging: \(PanelText.minutes($0)) until full." } ?? "Charging."
        }
        if battery.onPower { return battery.charge >= 95 ? "Charged, and on power." : "On power, and not charging now." }
        return battery.minutesRemaining.map { "On battery: about \(PanelText.minutes($0)) left." }
            ?? "On battery. macOS is working out how long it will last."
    }

    static func batteryCondition(_ battery: BatterySnapshot) -> String {
        var parts = ["Condition: \(battery.condition.title)"]
        if let cycles = battery.cycleCount { parts.append("\(cycles.formatted()) \(cycles == 1 ? "cycle" : "cycles")") }
        if let health = battery.health { parts.append("\(PanelText.percent(health)) of its first capacity") }
        return parts.joined(separator: " · ")
    }

    private var devices: some View {
        PanelCard {
            PanelSectionTitle(symbol: "keyboard.fill", title: "Device Batteries")
            VStack(alignment: .leading, spacing: 5) {
                ForEach(reading.devices) { device in
                    let low = device.percent < settings.alerts.deviceBatteryPercent
                    HStack(spacing: 7) {
                        Image(systemName: Self.deviceSymbol(device.name))
                            .font(.panel(11.5))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 16)
                            .accessibilityHidden(true)
                        Text(device.name).font(.panel(11.5)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 6)
                        SegmentBar(parts: [.init(value: Double(device.percent), color: low ? Theme.caution : Theme.accent)],
                                   whole: 100, height: 5)
                            .frame(width: 44)
                        Text("\(device.percent)%")
                            .font(.panel(11).monospacedDigit())
                            .foregroundStyle(low ? Theme.caution : Theme.textSecondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(device.name), \(device.percent)%")
                }
            }
        }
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
