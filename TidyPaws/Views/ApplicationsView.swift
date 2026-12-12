import SwiftUI
import TidyPawsKit

/// Applications: what it does and a Scan button, then the look at every app, and every app to choose from, each with
/// what it keeps around the Mac, to uninstall or reset.
struct ApplicationsView: View {
    let model: AppModel
    /// The Mac's own light or dark, for the list's panel.
    let colorScheme: ColorScheme
    private let page = AppModel.Page.applications

    var body: some View {
        Group {
            if model.snapshot == nil {
                WakingScene()
            } else if let work = model.snapshot?.work, work.tools.contains(where: page.tools.contains) {
                WorkingScene(model: model, page: page, work: work)
            } else if let report = model.snapshot?.cleaned, report.tools.contains(where: page.tools.contains) {
                ReportScene(model: model, page: page, report: report)
            } else if model.reviewing == .leftovers, let leftovers = model.results[.leftovers], !leftovers.groups.isEmpty {
                ReviewView(model: model, found: [leftovers])
                    .environment(\.colorScheme, colorScheme)
            } else if let inventory = model.apps {
                AppsPanel(model: model, inventory: inventory)
                    .environment(\.colorScheme, colorScheme)
            } else {
                LandingScene(model: model, page: page)
            }
        }
        .transition(.opacity)
    }
}

/// Every app, down the middle, with ways to narrow the list on the left and the app that's open on the right.
private struct AppsPanel: View {
    let model: AppModel
    let inventory: AppInventory
    @State private var filter = Filter.all
    @State private var search = ""
    @State private var order = Order.size
    /// The header's width: when it's narrow, what's only nice to know makes room for the switch in its middle.
    @State private var headerWidth: CGFloat = 1000

    enum Filter: Hashable {
        case all, unused, intelOnly
        case source(InstalledApp.Source)
        case vendor(String)

        var title: String {
            switch self {
            case .all: "All Apps"
            case .unused: "Unused"
            case .intelOnly: "Intel Only"
            case let .source(source): source.title
            case let .vendor(vendor): vendor
            }
        }

        var symbol: String {
            switch self {
            case .all: "square.grid.2x2"
            case .unused: "moon.zzz"
            case .intelOnly: "cpu"
            case .source(.appStore): "bag"
            case .source(.homebrew): "mug"
            case .source(.steam): "gamecontroller"
            case .source: "shippingbox"
            case .vendor: "building.2"
            }
        }

        func matches(_ app: InstalledApp, now: Date) -> Bool {
            switch self {
            case .all: true
            case .unused: app.isUnused(now: now)
            case .intelOnly: app.isIntelOnly
            case let .source(source): app.source == source
            case let .vendor(vendor): app.vendor == vendor
            }
        }
    }

    enum Order: String, CaseIterable, Identifiable {
        case size = "Size", name = "Name", lastOpened = "Last Opened"
        var id: Self { self }
    }

    /// The apps the filter and the search leave, in order.
    private var shown: [InstalledApp] {
        let now = Date()
        let words = search.trimmingCharacters(in: .whitespaces)
        let apps = inventory.apps.filter { app in
            filter.matches(app, now: now) && (words.isEmpty || app.name.localizedCaseInsensitiveContains(words)
                || (app.vendor?.localizedCaseInsensitiveContains(words) ?? false)
                || app.bundleID.localizedCaseInsensitiveContains(words))
        }
        return apps.sorted { a, b in
            switch order {
            case .size: a.size > b.size
            case .name: a.name.localizedStandardCompare(b.name) == .orderedAscending
            // Longest unopened first; those never recorded last.
            case .lastOpened: (a.lastUsed ?? .distantFuture) < (b.lastUsed ?? .distantFuture)
            }
        }
    }

    var body: some View {
        let apps = shown
        let selected = apps.first { $0.path == model.selectedApp } ?? apps.first
        VStack(spacing: 0) {
            header
            Divider()
            if model.appsSection == .updater {
                UpdaterPanel(model: model)
            } else {
                uninstaller(apps: apps, selected: selected)
            }
        }
        .foregroundStyle(Theme.textPrimary)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
        .padding(.top, 10)
        .padding(.trailing, 10)
        .padding(.bottom, 10)
        .ignoresSafeArea(edges: .top)
        .onExitCommand { search = "" }
    }

    @ViewBuilder private func uninstaller(apps: [InstalledApp], selected: InstalledApp?) -> some View {
            notes
            GeometryReader { proxy in
                // In a narrow window the app needs the room more; the list's menu narrows it then.
                let roomy = proxy.size.width >= 900
                HStack(spacing: 0) {
                    if roomy {
                        FiltersColumn(inventory: inventory, filter: $filter, leftovers: model.results[.leftovers]) {
                            model.reviewing = .leftovers
                        }
                        .frame(width: 200)
                        Divider()
                    }
                    AppsColumn(model: model, inventory: inventory, apps: apps, selected: selected?.path,
                               filter: $filter, showsFilterMenu: !roomy)
                        .frame(width: roomy ? 280 : 270)
                    Divider()
                    Group {
                        if let selected {
                            AppDetail(model: model, app: selected)
                                .id(selected.path)
                        } else if !search.isEmpty {
                            ContentUnavailableView.search(text: search)
                        } else {
                            ContentUnavailableView("No Apps Here", systemImage: filter.symbol,
                                                   description: Text("No app is \(filter == .unused ? "unused" : "in \(filter.title)")."))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
    }

    // MARK: Across the top

    private var header: some View {
        ZStack {
            Picker("Show", selection: Binding(get: { model.appsSection }, set: { section in
                if section == .updater { model.openUpdater() } else { model.appsSection = section }
            })) {
                Text("Uninstaller").tag(AppModel.AppsSection.uninstaller)
                Text(model.snapshot?.appUpdateCount.map { $0 > 0 ? "Updater (\($0))" : "Updater" } ?? "Updater")
                    .tag(AppModel.AppsSection.updater)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            HStack(spacing: 14) {
                if model.appsSection == .updater {
                    Button { model.checkAppUpdates() } label: {
                        Label("Check Again", systemImage: "arrow.clockwise")
                            .font(.body.weight(.medium))
                            .foregroundStyle(Theme.accentText)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("r")
                    .disabled(model.snapshot?.work != nil)
                    .help("Check every app for updates again")
                    if let checked = model.appUpdates?.checkedAt, headerWidth >= 860 {
                        Text("Checked \(Words.ago(checked).lowercased())")
                            .font(.callout)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                } else {
                    uninstallerControls
                }
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .frame(height: 50)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headerWidth = $0 }
    }

    @ViewBuilder private var uninstallerControls: some View {
                Button { model.scan(.applications) } label: {
                    Label("Look Again", systemImage: "arrow.clockwise")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.accentText)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("r")
                .help("Look at every app again")
                if headerWidth >= 900 {
                    Text("Looked \(Words.ago(inventory.scannedAt).lowercased())")
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: headerWidth >= 900 ? 170 : 140)
                HStack(spacing: 2) {
                    Text("Sort by:").foregroundStyle(Theme.textSecondary)
                    Menu(order.rawValue) {
                        Picker("Sort by", selection: $order) {
                            ForEach(Order.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .foregroundStyle(Theme.accentText)
                    .accessibilityLabel("Sort by \(order.rawValue)")
                }
    }

    @ViewBuilder private var notes: some View {
        if inventory.isPartial {
            PanelNote(symbol: "pause.circle", text: "The look was stopped before it was through, so some apps may be missing.")
        }
        if !inventory.unreadable.isEmpty {
            PanelNote(symbol: "lock",
                      text: "TidyPaws couldn’t look in \(Words.count(inventory.unreadable.count, "folder")). Give it Full Disk Access to see every app.") {
                Button("Full Disk Access…") { model.showsFullDiskAccess = true }
            }
        }
    }
}

/// The left-hand column: ways to narrow the list, each with how many apps it leaves.
private struct FiltersColumn: View {
    let inventory: AppInventory
    @Binding var filter: AppsPanel.Filter
    /// What removed apps left behind, and installers for apps that are here, with a row of its own that opens it.
    let leftovers: ToolResults?
    let openLeftovers: () -> Void

    var body: some View {
        let now = Date()
        let sources = InstalledApp.Source.allCases.filter { source in inventory.apps.contains { $0.source == source } }
        let vendors = Dictionary(grouping: inventory.apps.compactMap(\.vendor), by: { $0 })
            .filter { $0.value.count > 1 }.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                row(.all, now: now)
                row(.unused, now: now)
                row(.intelOnly, now: now)
                heading("From")
                ForEach(sources, id: \.self) { row(.source($0), now: now) }
                if !vendors.isEmpty {
                    heading("Made By")
                    ForEach(vendors, id: \.self) { row(.vendor($0), now: now) }
                }
                if let leftovers, !leftovers.groups.isEmpty {
                    heading("Removed Apps")
                    leftoversRow(leftovers)
                }
            }
            .padding(12)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func leftoversRow(_ leftovers: ToolResults) -> some View {
        HStack(spacing: 10) {
            Image(systemName: Tool.leftovers.symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.accentText)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Leftovers")
                Text(Words.size(leftovers.bytes))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture(perform: openLeftovers)
        .help(Tool.leftovers.purpose)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Leftovers, \(Words.size(leftovers.bytes))")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openLeftovers() }
    }

    private func row(_ option: AppsPanel.Filter, now: Date) -> some View {
        let isSelected = option == filter
        let count = inventory.apps.filter { option.matches($0, now: now) }.count
        return HStack(spacing: 10) {
            Image(systemName: option.symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.accentText)
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(option.title)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text(count.formatted())
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.accent.opacity(0.16)) }
        }
        .contentShape(Rectangle())
        .onTapGesture { filter = option }
        .help(option == .unused ? "Apps not opened for six months" : option == .intelOnly
            ? "Apps made only for Intel Macs, which run through Rosetta" : option.title)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(option.title), \(count)")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { filter = option }
    }
}

/// The middle column: the apps, each with its size and when it was last opened.
private struct AppsColumn: View {
    let model: AppModel
    let inventory: AppInventory
    let apps: [InstalledApp]
    let selected: String?
    @Binding var filter: AppsPanel.Filter
    /// The filters as a menu at the top, when the window's too narrow for their column.
    let showsFilterMenu: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if showsFilterMenu {
                    Menu {
                        Picker("Show", selection: $filter) {
                            Text("All Apps").tag(AppsPanel.Filter.all)
                            Text("Unused").tag(AppsPanel.Filter.unused)
                            Text("Intel Only").tag(AppsPanel.Filter.intelOnly)
                            ForEach(InstalledApp.Source.allCases, id: \.self) { Text($0.title).tag(AppsPanel.Filter.source($0)) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        if let leftovers = model.results[.leftovers], !leftovers.groups.isEmpty {
                            Divider()
                            Button("Leftovers of Removed Apps (\(Words.size(leftovers.bytes)))…") { model.reviewing = .leftovers }
                        }
                    } label: {
                        Text(filter.title).font(.headline)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .foregroundStyle(Theme.accentText)
                } else {
                    Text(filter.title).font(.headline)
                }
                Spacer()
                Text("\(Words.count(apps.count, "app")), \(Words.size(apps.reduce(0) { $0 + $1.size }))")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(apps) { app in row(app) }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
        }
    }

    private func row(_ app: InstalledApp) -> some View {
        let isSelected = app.path == selected
        return HStack(spacing: 11) {
            Image(nsImage: FileIcons.icon(app.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(app.name).font(.body.weight(.semibold)).lineLimit(1)
                    if app.isIntelOnly { Badge(text: "Intel") }
                    if app.refusal != nil {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                            .help("TidyPaws leaves this app alone")
                    }
                }
                Text(AppWords.opened(app))
                    .font(.caption)
                    .foregroundStyle(app.isUnused() ? Theme.caution : Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(Words.size(app.size))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accent.opacity(0.16)) }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.selectedApp = app.path }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(app.name), \(Words.size(app.size)), \(AppWords.opened(app))")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { model.selectedApp = app.path }
    }
}

/// The right-hand column: one app, what's known of it, and everything it keeps around the Mac, to tick what goes with
/// it; Uninstall and Reset along the foot.
private struct AppDetail: View {
    let model: AppModel
    let app: InstalledApp

    private var files: ToolResults? { model.files(of: app) }
    /// Its files, without the app itself, which the top of the column stands for.
    private var groups: [ResultGroup] { files?.groups.filter { $0.id != AppFileKind.app.rawValue } ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    about
                    facts
                    warnings
                    kept
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            bar
        }
        .task(id: app) { model.loadFiles(of: app) }
    }

    private var about: some View {
        HStack(spacing: 16) {
            Image(nsImage: FileIcons.icon(app.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                Text([app.version.map { "Version \($0)" }, app.vendor, app.source == .other ? nil : app.source.title]
                    .compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var facts: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 7) {
            GridRow {
                Text("Takes").foregroundStyle(Theme.textSecondary)
                Text(app.refusal != nil ? Words.size(app.appSize)
                     : "\(Words.size(app.size)): the app \(Words.size(app.appSize)), what it keeps \(Words.size(app.filesBytes))")
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            if app.sharesSpace, app.refusal == nil {
                GridRow {
                    Text("Frees").foregroundStyle(Theme.textSecondary)
                    Text("Removing the app frees about \(Words.size(app.appBytes)) for now. The rest of it is shared with copies of it, or kept in a snapshot macOS or Time Machine made, and is freed once those go too.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            GridRow {
                Text("Opened").foregroundStyle(Theme.textSecondary)
                Text(app.lastUsed.map { Words.ago($0) } ?? "macOS has no record of it being opened")
            }
            GridRow {
                Text("Where").foregroundStyle(Theme.textSecondary)
                HStack(spacing: 8) {
                    Text(Words.path(app.path)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Button("Show in Finder") { model.reveal(app.path) }
                        .buttonStyle(.link)
                        .foregroundStyle(Theme.accentText)
                }
            }
            if let cask = app.cask {
                GridRow {
                    Text("Cask").foregroundStyle(Theme.textSecondary)
                    Text("Homebrew installed it as “\(cask)”.")
                }
            }
        }
        .font(.callout)
    }

    @ViewBuilder private var warnings: some View {
        if let refusal = app.refusal {
            DetailNote(symbol: "lock.fill", text: refusal)
        }
        if app.isIntelOnly {
            DetailNote(symbol: "cpu", text: "It’s made only for Intel Macs, so it runs through Rosetta, which Apple is phasing out after macOS 27. Look for a newer version made for Apple silicon.")
        }
        if app.isRunning, app.refusal == nil {
            DetailNote(symbol: "macwindow", text: "It’s open. TidyPaws asks it to quit before removing anything, the way quitting it yourself would.")
        }
    }

    @ViewBuilder private var kept: some View {
        if app.refusal == nil { keptList }
    }

    @ViewBuilder private var keptList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("What It Keeps Around Your Mac").font(.headline)
            Text("Found by its bundle ID, its app groups and Homebrew’s list for it. What’s only named like it isn’t ticked, and what another app shares is left out.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
        if files == nil {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Reading…").foregroundStyle(Theme.textSecondary)
            }
        } else if groups.isEmpty {
            Text("TidyPaws found nothing else of it.")
                .foregroundStyle(Theme.textSecondary)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    GroupSection(model: model, app: app, group: group, palette: .at(index + 1), locked: app.refusal != nil)
                }
            }
        }
    }

    // MARK: Along the foot

    private var bar: some View {
        let chosen = model.chosenFiles(of: app)
        let bytes = chosen.reduce(0) { $0 + $1.bytes }
        let locked = app.refusal != nil
        return HStack(spacing: 12) {
            Image(systemName: "pawprint.fill")
                .foregroundStyle(Theme.accentText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(locked ? "TidyPaws leaves this app alone" : chosen.isEmpty ? "Just the app" : "The app and \(Words.count(chosen.count, "item"))")
                    .font(.headline)
                    .lineLimit(1)
                if !locked {
                    Text("Frees about \(Words.size(app.appBytes + bytes))")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer()
            Button("Reset…") { model.confirmRemoving(app, keepApp: true) }
                .controlSize(.large)
                .fixedSize()
                .disabled(locked || chosen.isEmpty || files == nil)
                .help("Remove what it keeps, and keep the app: it starts afresh, as if it were new")
            PawButton("Uninstall", look: .teal) { model.confirmRemoving(app, keepApp: false) }
                .fixedSize()
                .disabled(locked || files == nil)
                .help("Move the app to the Trash, with what’s ticked")
        }
        .padding(.horizontal, 18)
        .frame(height: 64)
        .background(Theme.canvas)
    }
}

/// One kind of thing an app keeps, with a tick for all of it, and each thing of that kind.
private struct GroupSection: View {
    let model: AppModel
    let app: InstalledApp
    let group: ResultGroup
    let palette: TilePalette
    let locked: Bool

    var body: some View {
        let ticked = group.items.filter { model.isChosen($0, of: app) }.count
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Toggle(isOn: Binding(get: { ticked == group.items.count }, set: { model.choose(group, of: app, $0) })) {
                    Text("Tick all \(group.title)")
                }
                .toggleStyle(TickBoxStyle(mixed: ticked > 0 && ticked < group.items.count))
                .disabled(locked)
                IconTile(symbol: group.symbol ?? "doc", palette: palette, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.title).font(.body.weight(.semibold))
                    Text(group.description)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(Words.size(group.bytes))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }
            VStack(spacing: 0) {
                ForEach(group.items) { item in
                    FileRow(model: model, app: app, item: item, locked: locked)
                    if item.id != group.items.last?.id { Divider().padding(.leading, 64) }
                }
            }
            .padding(.leading, 30)
        }
    }
}

/// Something an app keeps: where it is, why TidyPaws thinks it's the app's, and its size.
private struct FileRow: View {
    let model: AppModel
    let app: InstalledApp
    let item: ResultItem
    let locked: Bool

    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { model.isChosen(item, of: app) }, set: { _ in model.toggle(item, of: app) })) {
                Text(item.name)
            }
            .toggleStyle(TickBoxStyle())
            .disabled(locked)
            Image(nsImage: FileIcons.icon(item.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(Words.path(item.path))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let note = item.note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .italic()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(Words.size(item.bytes))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 70, alignment: .trailing)
            Button { model.reveal(item.path) } label: {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
            }
            .buttonStyle(.plain)
            .help("Show in Finder")
            .accessibilityLabel("Show \(item.name) in Finder")
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { if !locked { model.toggle(item, of: app) } }
        .contextMenu {
            Button("Show in Finder") { model.reveal(item.path) }
        }
    }
}

/// Something to know about an app, in its column.
struct DetailNote: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Theme.caution).frame(width: 18)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.caution.opacity(0.1)))
    }
}

/// A line across the top of the panel, about something that needs attention.
struct PanelNote<Action: View>: View {
    let symbol: String
    let text: String
    /// Caution's, or the accent's for news that's good.
    var color = Theme.caution
    @ViewBuilder var action: Action

    init(symbol: String, text: String, color: Color = Theme.caution, @ViewBuilder action: () -> Action = { EmptyView() }) {
        self.symbol = symbol
        self.text = text
        self.color = color
        self.action = action()
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            action
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(color.opacity(0.1))
    }
}

/// A small label beside an app's name.
struct Badge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.caution)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().strokeBorder(Theme.caution.opacity(0.6)))
    }
}

enum AppWords {
    /// "Opened 3 months ago", or that macOS never noted it.
    static func opened(_ app: InstalledApp) -> String {
        guard let used = app.lastUsed else { return "Never noted as opened" }
        let ago = Words.ago(used)
        return "Opened " + (ago == "Just now" ? "just now" : ago.prefix(1).lowercased() + ago.dropFirst())
    }
}

/// Asks before an app is uninstalled or reset, saying what goes where.
struct ConfirmAppRemovalSheet: View {
    let model: AppModel
    let choice: AppModel.AppRemovalChoice
    @Environment(\.dismiss) private var dismiss

    private var app: InstalledApp { choice.app }

    var body: some View {
        let chosen = model.chosenFiles(of: app)
        let groups = model.files(of: app)?.groups ?? []
        let admin = chosen.filter { item in groups.first { $0.items.contains { $0.id == item.id } }?.needsAdmin == true }.count
        let trashed = chosen.count - admin + (choice.keepApp ? 0 : 1)
        let bytes = chosen.reduce(0) { $0 + $1.bytes } + (choice.keepApp ? 0 : app.appBytes)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: FileIcons.icon(app.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 60, height: 60)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(choice.keepApp ? "Reset \(app.name)?" : "Uninstall \(app.name)?").font(.title2.bold())
                    Text(choice.keepApp
                         ? "\(Words.count(chosen.count, "item")) it keeps go, and the app stays: it starts afresh, as if it were new. Frees about \(Words.size(bytes))."
                         : chosen.isEmpty ? "Just the app, which frees about \(Words.size(bytes))."
                         : "The app and \(Words.count(chosen.count, "item")) it keeps around your Mac, which frees about \(Words.size(bytes)).")
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if app.isRunning {
                Label("\(app.name) is open, so TidyPaws asks it to quit first. If it doesn’t, nothing is removed.",
                      systemImage: "macwindow")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if trashed > 0 {
                Label("\(Words.count(trashed, "item")) will go to the Trash. Activity can put them back.", systemImage: "trash")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if admin > 0 {
                Label("\(Words.count(admin, "item")) kept for every account will be deleted, after macOS asks for an administrator’s password once.",
                      systemImage: "lock.fill")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Label("What macOS let it do, such as use the camera or your files, is forgotten with it.", systemImage: "hand.raised")
                .fixedSize(horizontal: false, vertical: true)
            if !choice.keepApp {
                Label("If macOS won’t let TidyPaws move the app, it asks Finder to, and macOS may ask you to allow that.",
                      systemImage: "folder")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Each item is checked again just before it goes. Anything that changed since TidyPaws looked is left.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(choice.keepApp ? "Reset" : "Uninstall") { model.remove(choice) }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .labelStyle(SheetLineStyle())
        .padding(24)
        .frame(width: 480)
    }
}
