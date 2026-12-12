import AppKit
import SwiftUI
import TidyPawsKit

/// A tile's details, beside the panel: a big chart of it, cards on what its figures mean, and the apps using the most of
/// it. Like the panel, it only shows: its buttons open TidyPaws, quit an app politely, eject a drive or test the
/// connection's speed.
struct MonitorDetailView: View {
    let monitor: MonitorModel

    static let width: CGFloat = 392

    private var reading: MonitorReading { monitor.reading }
    private var settings: TidySettings { monitor.settings }
    private var history: MonitorHistory { monitor.history }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let section = monitor.detail {
                HStack(alignment: .center) {
                    Text(title(section))
                        .font(PanelLook.figure(22))
                        .foregroundStyle(PanelLook.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button { monitor.detail = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(PanelSquareStyle())
                        .help("Hide the details")
                        .accessibilityLabel("Hide the details")
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) { content(section) }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 18)
                }
                .frame(maxHeight: monitor.scrollHeight + 60)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: Self.width)
        .background(PanelBackdrop(glow: UnitPoint(x: 0.27, y: 0.3)))
        .environment(\.colorScheme, .dark)
        .tint(PanelLook.accent)
    }

    private func title(_ section: PanelSection) -> String {
        switch section {
        case .storage: reading.storage?.startup?.name ?? "Storage"
        case .network: reading.network?.primary == nil ? "Network" : reading.networkName ?? "Network"
        case .deviceBatteries: "Devices"
        default: section.title
        }
    }

    @ViewBuilder private func content(_ section: PanelSection) -> some View {
        switch section {
        case .storage: storage
        case .memory: memory
        case .processor: processor
        case .battery: battery
        case .network: network
        case .diskActivity: diskActivity
        case .deviceBatteries: devices
        case .health: EmptyView()
        }
    }

    // MARK: Storage

    @ViewBuilder private var storage: some View {
        if let startup = reading.storage?.startup {
            let low = startup.freeFraction < settings.alerts.lowSpaceFraction
            let used = max(startup.total - startup.available - startup.purgeable, 0)
            HStack(spacing: 20) {
                RingChart(parts: MonitorPanelView.storageParts(startup, low: low), whole: Double(startup.total),
                          lineWidth: 20) {
                    RingCenter(value: PanelText.bytes(startup.usable), caption: "available",
                               detail: "of \(PanelText.bytes(startup.total))")
                }
                .frame(width: 160, height: 160)
                VStack(alignment: .leading, spacing: 12) {
                    KeyFigure(color: low ? PanelLook.alarm : PanelLook.teal, name: "Used", value: PanelText.bytes(used))
                    if startup.purgeable >= 1_000_000 {
                        // Only ever "about": macOS doesn't say how much it would clear.
                        KeyFigure(color: PanelLook.mint, name: "Purgeable", value: "about \(PanelText.bytes(startup.purgeable))")
                            .help("What macOS clears by itself when it needs the room, such as local Time Machine "
                                + "snapshots and copies of iCloud files. macOS doesn’t say exactly how much.")
                    }
                    KeyFigure(color: PanelLook.track, name: "Free", value: PanelText.bytes(startup.available))
                }
                Spacer(minLength: 0)
            }
        } else {
            PanelNote("Reading the startup disk…")
        }
        HStack(alignment: .top, spacing: 10) {
            trashCard
            InfoCard(symbol: "circle.hexagongrid.fill", title: "Space Map",
                     text: "See what takes up the room, folder by folder.",
                     link: ("Open", { monitor.onOpen("spacemap") }))
        }
        .fixedSize(horizontal: false, vertical: true)
        let drives = reading.storage?.external ?? []
        if !drives.isEmpty {
            DetailList(title: "Drives") {
                ForEach(drives) { drive in driveRow(drive) }
            }
        }
    }

    /// The Trash, measured: TidyPaws never empties it from here, as nothing is removed without the window's
    /// confirmation. Review opens Tidy Up, where Trash Bins shows what's in it.
    private var trashCard: some View {
        let bytes = reading.trashBytes
        let limit = settings.alerts.trashLimit
        let over = bytes.map { $0 > limit } ?? false
        let text = if bytes == nil {
            "TidyPaws needs Full Disk Access to measure it."
        } else if bytes == 0 {
            "Nothing’s in it."
        } else if over {
            "That’s over the \(PanelText.bytes(limit)) you set in Settings."
        } else {
            "Under the \(PanelText.bytes(limit)) you set in Settings."
        }
        return InfoCard(symbol: bytes == 0 ? "trash" : "trash.fill", title: "Trash",
                        value: bytes.map { $0 == 0 ? "Empty" : PanelText.bytes($0) } ?? "–",
                        valueColor: over ? PanelLook.caution : PanelLook.text, text: text,
                        link: bytes == 0 ? nil : ("Review", { monitor.onOpen("tidyup") }))
    }

    private func driveRow(_ drive: StorageSnapshot.Volume) -> some View {
        let full = !drive.isReadOnly && drive.freeFraction < settings.alerts.externalFullFraction
        let ejecting = monitor.ejecting.contains(drive.path)
        return HStack(spacing: 10) {
            PanelIcon(symbol: drive.isReadOnly ? "opticaldiscdrive.fill" : "externaldrive.fill", palette: .blue, size: 28)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(drive.name).font(.system(size: 13, weight: .medium)).foregroundStyle(PanelLook.text)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Text(drive.isReadOnly ? "Read only"
                        : "\(PanelText.bytes(drive.usable)) free of \(PanelText.bytes(drive.total))")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(full ? PanelLook.caution : PanelLook.secondary)
                        .lineLimit(1)
                }
                if !drive.isReadOnly {
                    PanelBar(parts: [ChartPart(value: Double(drive.total - drive.usable),
                                               color: full ? PanelLook.caution : PanelLook.teal)],
                             whole: Double(drive.total), height: 5)
                }
            }
            Button { monitor.eject(drive) } label: {
                if ejecting { ProgressView().controlSize(.small) } else { Image(systemName: "eject.fill") }
            }
            .buttonStyle(PanelSquareStyle())
            .disabled(ejecting)
            .help("Eject “\(drive.name)”")
            .accessibilityLabel("Eject \(drive.name)")
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    // MARK: Memory

    @ViewBuilder private var memory: some View {
        if let memory = reading.memory {
            HStack(spacing: 20) {
                RingChart(parts: MonitorPanelView.memoryParts(memory), whole: Double(memory.total), lineWidth: 20) {
                    RingCenter(value: PanelText.memory(memory.used), caption: "used",
                               detail: "of \(PanelText.memory(memory.total))")
                }
                .frame(width: 160, height: 160)
                VStack(alignment: .leading, spacing: 12) {
                    KeyFigure(color: PanelLook.teal, name: "Apps", value: PanelText.memory(memory.app))
                    KeyFigure(color: PanelLook.mint, name: "Wired", value: PanelText.memory(memory.wired))
                        .help("What macOS keeps for itself")
                    KeyFigure(color: PanelLook.sky, name: "Compressed", value: PanelText.memory(memory.compressed))
                        .help("What macOS squeezed to make room")
                }
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: 10) {
                InfoCard(symbol: "gauge.with.dots.needle.33percent", title: "Pressure", value: memory.pressure.title,
                         valueColor: MonitorPanelView.color(memory.pressure), text: Self.pressureText(memory.pressure))
                InfoCard(symbol: "arrow.left.arrow.right", title: "Swap", value: PanelText.memory(memory.swapUsed),
                         text: memory.swapUsed == 0 ? "Nothing has been moved out to the disk."
                             : "What macOS moved out to the disk to make room. A little is normal.")
            }
            .fixedSize(horizontal: false, vertical: true)
            consumers(reading.topMemory, measure: "Memory") { PanelText.memory($0.memory) }
        } else {
            PanelNote("Reading memory…")
        }
    }

    static func pressureText(_ pressure: MemoryPressure) -> String {
        switch pressure {
        case .normal: "Your Mac has the memory it needs."
        case .warning: "macOS is working hard to find memory. Quitting apps you aren’t using gives some back."
        case .critical: "macOS is very short of memory and may ask apps to give some back. Quitting apps you aren’t using helps."
        }
    }

    @ViewBuilder
    private func consumers(_ list: [MonitorReading.Consumer], measure: String,
                           value: @escaping (MonitorReading.Consumer) -> String) -> some View {
        if !list.isEmpty {
            DetailList(title: "Using the Most", trailing: measure) {
                ForEach(list) { consumer in ConsumerRow(consumer: consumer, value: value(consumer), monitor: monitor) }
            }
        }
    }

    // MARK: Processor

    @ViewBuilder private var processor: some View {
        if let cpu = reading.cpu {
            VStack(alignment: .leading, spacing: 12) {
                ZStack(alignment: .topLeading) {
                    HistoryChart(series: [.init(values: history.apps, color: PanelLook.teal),
                                          .init(values: history.system, color: PanelLook.sky)],
                                 ceiling: 1, stacked: true, grid: true)
                    Text("100%").font(.system(size: 10).monospacedDigit()).foregroundStyle(PanelLook.secondary)
                        .padding(.top, -2)
                }
                .frame(height: 112)
                HStack(alignment: .top) {
                    KeyFigure(color: PanelLook.teal, name: "Apps", value: PanelText.percent(cpu.user))
                    Spacer()
                    KeyFigure(color: PanelLook.sky, name: "macOS", value: PanelText.percent(cpu.system))
                    Spacer()
                    KeyFigure(color: PanelLook.track, name: "Idle", value: PanelText.percent(cpu.usage.map { 1 - $0 }))
                }
            }
            .padding(14)
            .panelCard()
            HStack(alignment: .top, spacing: 10) {
                let long = (cpu.uptime ?? 0) > 7 * 24 * 60 * 60
                InfoCard(symbol: "clock.fill", title: "Up For", value: cpu.uptime.map(Self.uptime) ?? "–",
                         text: long ? "A restart now and then clears out what has built up."
                             : "Your Mac was restarted not long ago.")
                InfoCard(symbol: "cpu", title: "Cores", value: "\(cpu.logicalCores)",
                         text: cpu.performanceCores.flatMap { performance in
                             cpu.efficiencyCores.map { "\(performance) for performance and \($0) for efficiency." }
                         } ?? "Each takes its share of the work.")
            }
            .fixedSize(horizontal: false, vertical: true)
            consumers(reading.topCPU, measure: "Processor") { PanelText.percent($0.cpu) }
        } else {
            PanelNote("Reading the processor…")
        }
    }

    /// "3 days", "5 hours": how long since the Mac started, in its biggest unit.
    static func uptime(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 1
        formatter.allowedUnits = seconds >= 86_400 ? [.day] : seconds >= 3600 ? [.hour] : [.minute]
        return formatter.string(from: max(seconds, 60)) ?? ""
    }

    // MARK: Battery

    @ViewBuilder private var battery: some View {
        if let battery = reading.battery {
            let low = battery.charge <= 20 && !battery.onPower
            HStack(spacing: 20) {
                SegmentRing(fraction: Double(battery.charge) / 100, color: low ? PanelLook.caution : PanelLook.teal) {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text("\(battery.charge)").font(PanelLook.figure(40))
                        Text("%").font(PanelLook.figure(18, .semibold))
                    }
                    .foregroundStyle(PanelLook.text)
                }
                .frame(width: 160, height: 160)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.batteryTitle(battery))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PanelLook.text)
                    Text(Self.batteryDetail(battery))
                        .font(.system(size: 12.5))
                        .foregroundStyle(PanelLook.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let cycles = battery.cycleCount {
                        Text(cycles.formatted())
                            .font(PanelLook.figure(22))
                            .foregroundStyle(PanelLook.text)
                            .padding(.top, 10)
                        Text(cycles == 1 ? "charge cycle" : "charge cycles")
                            .font(.system(size: 12.5))
                            .foregroundStyle(PanelLook.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            InfoCard(symbol: "heart.fill", title: "Condition", value: battery.condition.title,
                     valueColor: battery.condition == .serviceRecommended ? PanelLook.alarm : PanelLook.text,
                     text: Self.conditionText(battery))
            if settings.shows(.deviceBatteries), !reading.devices.isEmpty { deviceList }
        } else {
            PanelNote("This Mac has no battery.")
        }
    }

    static func batteryTitle(_ battery: BatterySnapshot) -> String {
        if battery.isCharging { return "Charging" }
        if battery.onPower { return battery.charge >= 95 ? "Charged" : "On Power" }
        return "On Battery"
    }

    static func batteryDetail(_ battery: BatterySnapshot) -> String {
        if battery.isCharging { return battery.minutesRemaining.map { "\(PanelText.minutes($0)) until full" } ?? "" }
        if battery.onPower { return battery.charge >= 95 ? "Running on power" : "Not charging now" }
        return battery.minutesRemaining.map { "About \(PanelText.minutes($0)) left" } ?? "macOS is working out how long it will last"
    }

    static func conditionText(_ battery: BatterySnapshot) -> String {
        let holds = battery.health.map { "It holds \(PanelText.percent($0)) of the charge it did when new. " } ?? ""
        switch battery.condition {
        case .serviceRecommended:
            return holds + "macOS recommends having it serviced: it doesn’t hold its charge as it should."
        default:
            return holds + "Mac batteries are made to keep 80% of their charge for 1,000 cycles."
        }
    }

    // MARK: Network and disk activity

    @ViewBuilder private var network: some View {
        let connected = reading.network.map { $0.primary != nil } ?? true
        VStack(alignment: .leading, spacing: 12) {
            HistoryChart(series: [.init(values: history.received, color: PanelLook.teal),
                                  .init(values: history.sent, color: PanelLook.sky)], grid: true)
                .frame(height: 100)
            HStack(alignment: .top) {
                KeyFigure(color: PanelLook.teal, name: "Receiving", value: PanelText.rate(reading.network?.receiveRate))
                Spacer()
                KeyFigure(color: PanelLook.sky, name: "Sending", value: PanelText.rate(reading.network?.sendRate))
                Spacer()
            }
        }
        .padding(14)
        .panelCard()
        if !connected { PanelNote("This Mac isn’t connected to a network.", color: PanelLook.caution) }
        if SpeedTest.isAvailable { speedTest }
    }

    @ViewBuilder private var speedTest: some View {
        let test = monitor.speedTest
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Speed Test", systemImage: "speedometer")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(PanelLook.text)
                Spacer()
                switch test.state {
                case .idle: Button("Test Speed") { test.run() }.buttonStyle(PanelPillStyle())
                case .running: ProgressView().controlSize(.small)
                case .done: Button("Test Again") { test.run() }.buttonStyle(PanelPillStyle())
                case .failed: Button("Try Again") { test.run() }.buttonStyle(PanelPillStyle())
                }
            }
            switch test.state {
            case .idle:
                PanelNote("Apple’s networkQuality measures your connection against Apple’s servers, in about 20 seconds.")
            case .running:
                PanelNote("Testing your connection… This takes about 20 seconds.")
            case let .done(result):
                HStack(alignment: .top) {
                    KeyFigure(color: PanelLook.teal, name: "Download", value: result.download.map(SpeedTest.speed) ?? "–")
                    Spacer()
                    KeyFigure(color: PanelLook.sky, name: "Upload", value: result.upload.map(SpeedTest.speed) ?? "–")
                    Spacer()
                }
                PanelNote(result.responsiveness.map { "Responsiveness: \(Int($0.rounded()).formatted()) round trips a minute. "
                    + "Tested at \(result.finished.formatted(date: .omitted, time: .shortened))." }
                    ?? "Tested at \(result.finished.formatted(date: .omitted, time: .shortened)).")
                    .help("Round trips a minute while the connection is busy: the more, the quicker it feels")
            case let .failed(reason):
                PanelNote(reason, color: PanelLook.caution)
            }
        }
        .padding(14)
        .panelCard()
    }

    private var diskActivity: some View {
        VStack(alignment: .leading, spacing: 12) {
            HistoryChart(series: [.init(values: history.read, color: PanelLook.teal),
                                  .init(values: history.written, color: PanelLook.sky)], grid: true)
                .frame(height: 100)
            HStack(alignment: .top) {
                KeyFigure(color: PanelLook.teal, name: "Reading", value: PanelText.rate(reading.disk?.readRate))
                Spacer()
                KeyFigure(color: PanelLook.sky, name: "Writing", value: PanelText.rate(reading.disk?.writeRate))
                Spacer()
            }
            PanelNote("How fast this Mac’s drives are being read and written, all of them together.")
        }
        .padding(14)
        .panelCard()
    }

    // MARK: Devices

    /// The devices on their own, under the details' own title.
    private var devices: some View { deviceRows(titled: nil) }

    /// The devices under the battery's details.
    private var deviceList: some View { deviceRows(titled: "Devices") }

    private func deviceRows(titled title: String?) -> some View {
        DetailList(title: title) {
            ForEach(reading.devices) { device in
                let low = device.percent < settings.alerts.deviceBatteryPercent
                HStack(spacing: 10) {
                    PanelIcon(symbol: MonitorPanelView.deviceSymbol(device.name), palette: .blue, size: 28)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(device.name).font(.system(size: 13, weight: .medium)).foregroundStyle(PanelLook.text)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 6)
                            Text("\(device.percent)%")
                                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(low ? PanelLook.caution : PanelLook.text)
                        }
                        PanelBar(parts: [ChartPart(value: Double(device.percent),
                                                   color: low ? PanelLook.caution : PanelLook.teal)], whole: 100, height: 5)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(device.name), \(device.percent)%")
            }
        }
    }
}

/// The figure in a ring's middle.
private struct RingCenter: View {
    let value: String
    let caption: String
    var detail: String?

    var body: some View {
        VStack(spacing: 0) {
            Text(value)
                .font(PanelLook.figure(24))
                .foregroundStyle(PanelLook.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption).font(.system(size: 12.5)).foregroundStyle(PanelLook.secondary)
            if let detail { Text(detail).font(.system(size: 12.5)).foregroundStyle(PanelLook.secondary) }
        }
        .padding(.horizontal, 22)
    }
}

/// A card on what a figure means: its name and the figure across the top, a sentence under it, and what to do about it.
struct InfoCard: View {
    let symbol: String
    let title: String
    var value: String?
    var valueColor = PanelLook.text
    let text: String
    var link: (title: String, action: () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PanelLook.accent)
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(PanelLook.text).lineLimit(1)
                Spacer(minLength: 4)
                if let value {
                    Text(value).font(.system(size: 13.5, weight: .semibold).monospacedDigit()).foregroundStyle(valueColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Rectangle().fill(PanelLook.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 8) {
                PanelNote(text)
                Spacer(minLength: 0)
                if let link {
                    Button(link.title, action: link.action).buttonStyle(PanelPillStyle())
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .panelCard(radius: 14)
    }
}

/// A titled list on a card: drives, devices, the apps using the most.
struct DetailList<Rows: View>: View {
    let title: String?
    var trailing: String?
    @ViewBuilder var rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                HStack {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(PanelLook.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let trailing { Text(trailing).font(.system(size: 12)).foregroundStyle(PanelLook.secondary) }
                }
            }
            VStack(alignment: .leading, spacing: 2) { rows }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .panelCard(radius: 14)
        }
    }
}
