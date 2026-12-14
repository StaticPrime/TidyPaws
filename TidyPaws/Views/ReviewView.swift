import SwiftUI
import TidyPawsKit

/// What a scan found, to choose from: the tools down the left, each tool's kinds of junk in the middle, and the
/// kind's items on the right, with what's ticked and Clean along the foot.
struct ReviewView: View {
    let model: AppModel
    /// Every tool's finds: the review shows one tool's at a time.
    let found: [ToolResults]
    @State private var groupID: String?
    @State private var search = ""
    @State private var searching = false
    @State private var order = Order.size
    @FocusState private var searchFocused: Bool

    enum Order: String, CaseIterable, Identifiable {
        case size = "Size", name = "Name", date = "Date"
        var id: Self { self }
    }

    /// The tool whose finds are open.
    private var results: ToolResults { found.first { $0.tool == model.reviewing } ?? found[0] }
    private var tool: Tool { results.tool }
    /// The tools there's something to choose from in.
    private var choices: [Tool] { found.filter { !$0.groups.isEmpty }.map(\.tool) }

    /// The groups to show, each with the items that match the search, in order.
    private var shown: [(index: Int, group: ResultGroup)] {
        let words = search.trimmingCharacters(in: .whitespaces)
        var groups: [(index: Int, group: ResultGroup)] = []
        for (index, var group) in results.groups.enumerated() {
            if !words.isEmpty {
                group.items = group.items.filter {
                    $0.name.localizedCaseInsensitiveContains(words) || $0.path.localizedCaseInsensitiveContains(words)
                }
                if group.items.isEmpty { continue }
            }
            group.items.sort(by: itemOrder)
            groups.append((index, group))
        }
        return order == .name ? groups.sorted { $0.group.title.localizedStandardCompare($1.group.title) == .orderedAscending }
            : groups.sorted { $0.group.bytes > $1.group.bytes }
    }

    private func itemOrder(_ a: ResultItem, _ b: ResultItem) -> Bool {
        switch order {
        case .size: a.bytes > b.bytes
        case .name: a.name.localizedStandardCompare(b.name) == .orderedAscending
        case .date: (a.modified ?? a.lastUsed ?? .distantPast) < (b.modified ?? b.lastUsed ?? .distantPast)
        }
    }

    var body: some View {
        let groups = shown
        let selected = groups.first { $0.group.id == groupID } ?? groups.first
        VStack(spacing: 0) {
            header
            Divider()
            notes
            GeometryReader { proxy in
                // In a narrow window the items need the room more; the middle column names the tool too.
                let roomy = proxy.size.width >= 900
                HStack(spacing: 0) {
                    if roomy {
                        toolsColumn
                            .frame(width: 220)
                        Divider()
                    }
                    GroupsColumn(model: model, tool: tool, others: roomy ? [] : choices, groups: groups,
                                 selected: selected?.group.id) { groupID = $0 }
                        .frame(width: roomy ? 270 : 260)
                    Divider()
                    Group {
                        if let selected {
                            ItemsColumn(model: model, tool: tool, group: selected.group, palette: .at(selected.index))
                        } else {
                            ContentUnavailableView.search(text: search)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            bar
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
        .onExitCommand { back() }
    }

    private func back() {
        if searching {
            search = ""
            searching = false
        } else {
            model.reviewing = nil
        }
    }

    // MARK: Across the top

    private var header: some View {
        ZStack {
            Text(Tool.clutter.contains(tool) ? "Choose What You No Longer Need"
                 : tool == .privacy ? "Choose What to Clear" : "Choose What to Clean")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 14) {
                Button { model.reviewing = nil } label: {
                    Label("Back", systemImage: "chevron.left")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.accentText)
                }
                .buttonStyle(.plain)
                .help("Back to the summary")
                Spacer()
                if searching {
                    TextField("Search", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .focused($searchFocused)
                        .onAppear { searchFocused = true }
                } else {
                    Button { searching = true } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("f")
                    .help("Search")
                    .accessibilityLabel("Search")
                }
                if tool == .similarImages {
                    let level = model.settings.similarityLevel
                    HStack(spacing: 2) {
                        Text("Match:").foregroundStyle(Theme.textSecondary)
                        Menu(level.title) {
                            Picker("Match", selection: Binding(get: { model.settings.similarityLevel },
                                                               set: { model.match(similarImagesAt: $0) })) {
                                ForEach(SimilarityLevel.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .foregroundStyle(Theme.accentText)
                        .help(level.explanation)
                        .accessibilityLabel("Match \(level.title)")
                        .accessibilityHint(level.explanation)
                    }
                }
                if tool == .largeFiles {
                    HStack(spacing: 2) {
                        Text("Group by:").foregroundStyle(Theme.textSecondary)
                        Menu(Self.title(model.largeFilesGrouping)) {
                            Picker("Group by", selection: Binding(get: { model.largeFilesGrouping },
                                                                  set: { model.group(largeFilesBy: $0) })) {
                                ForEach(LargeFilesScan.Grouping.allCases, id: \.self) { Text(Self.title($0)).tag($0) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .foregroundStyle(Theme.accentText)
                        .accessibilityLabel("Group by \(Self.title(model.largeFilesGrouping))")
                    }
                }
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
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .frame(height: 50)
    }

    static func title(_ grouping: LargeFilesScan.Grouping) -> String {
        switch grouping {
        case .kind: "Kind"
        case .size: "Size"
        case .lastOpened: "Last Opened"
        }
    }

    @ViewBuilder private var notes: some View {
        if results.isPartial {
            CardNote(symbol: "pause.circle", text: "The scan was stopped before it was through, so there may be more.")
        }
        if !results.unreadable.isEmpty {
            CardNote(symbol: "lock",
                     text: "TidyPaws couldn’t look in \(Words.count(results.unreadable.count, "folder")). Give it Full Disk Access to see everything.") {
                Button("Full Disk Access…") { model.showsFullDiskAccess = true }
            }
        }
    }

    // MARK: The tools

    private var toolsColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(found, id: \.tool) { results in toolRow(results) }
            }
            .padding(12)
        }
    }

    private func toolRow(_ results: ToolResults) -> some View {
        let tool = results.tool
        let tickable = results.groups.flatMap(\.items).filter { $0.blockedBy == nil }
        let ticked = tickable.filter { model.isChosen($0, in: tool) }.count
        let isSelected = tool == self.tool
        let empty = results.groups.isEmpty
        return HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { !tickable.isEmpty && ticked == tickable.count },
                                 set: { model.choose(all: tool, $0) })) { Text("Tick all \(tool.title)") }
                .toggleStyle(TickBoxStyle(mixed: ticked > 0 && ticked < tickable.count))
                .disabled(tickable.isEmpty)
            IconTile(symbol: tool.symbol, palette: .of(tool), size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(tool.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(empty ? "Nothing found" : Words.size(results.bytes))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accent.opacity(0.16)) }
        }
        .contentShape(Rectangle())
        .onTapGesture { if !empty { model.reviewing = tool } }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { if !empty { model.reviewing = tool } }
    }

    // MARK: Along the foot

    private var bar: some View {
        let tools = found.map(\.tool)
        let bytes = model.chosenBytes(tools)
        let count = model.chosenItems(tools).count
        return HStack(spacing: 12) {
            Image(systemName: "pawprint.fill")
                .foregroundStyle(Theme.accentText)
                .accessibilityHidden(true)
            Text(count == 0 ? "Nothing ticked" : "\(Words.count(count, "item")) ticked")
                .font(.headline)
            if count > 0 {
                Text(Words.size(bytes))
                    .font(.system(.headline, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if tool == .duplicates, !model.chosenItems(.duplicates).isEmpty {
                Button("Keep Both, Free the Space") { model.confirm([.duplicates], sharingSpace: true) }
                    .controlSize(.large)
                    .disabled(model.snapshot?.work != nil)
                    .help("Keep every copy, and have the ticked ones share their bytes with the copy that stays")
            }
            PawButton(Words.cleaning(tools, bytes), look: .teal) { model.confirm(tools) }
                .keyboardShortcut(searching ? nil : .defaultAction)
                .disabled(count == 0 || model.snapshot?.work != nil)
        }
        .padding(.horizontal, 18)
        .frame(height: 64)
        .background(Theme.canvas)
    }
}

/// The middle column: the tool, what it's for, and its kinds of junk.
private struct GroupsColumn: View {
    let model: AppModel
    let tool: Tool
    /// The tools to switch to from here, when the window's too narrow to list them on the left.
    let others: [Tool]
    let groups: [(index: Int, group: ResultGroup)]
    let selected: String?
    let select: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 6) {
                    if others.count > 1 {
                        Menu {
                            Picker("Tool", selection: Binding(get: { tool }, set: { model.reviewing = $0 })) {
                                ForEach(others, id: \.self) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        } label: {
                            HStack(spacing: 6) {
                                Text(tool.title).font(.title2.weight(.semibold))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(Theme.accentText)
                            }
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Show another tool’s finds")
                        .accessibilityLabel("\(tool.title), choose another tool")
                    } else {
                        Text(tool.title).font(.title2.weight(.semibold))
                    }
                    Text(tool.purpose)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
                ForEach(groups, id: \.group.id) { entry in
                    row(entry.group, palette: .at(entry.index))
                }
            }
            .padding(14)
            .padding(.top, 6)
        }
    }

    private func row(_ group: ResultGroup, palette: TilePalette) -> some View {
        let tickable = group.items.filter { $0.blockedBy == nil }
        let ticked = tickable.filter { model.isChosen($0, in: tool) }.count
        let isSelected = group.id == selected
        return HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { !tickable.isEmpty && ticked == tickable.count },
                                 set: { model.choose(group, in: tool, $0) })) { Text("Tick all \(group.title)") }
                .toggleStyle(TickBoxStyle(mixed: ticked > 0 && ticked < tickable.count))
                .disabled(tickable.isEmpty)
            // A browser's own icon, while it's on the Mac.
            if tool == .privacy, let browser = group.items.first?.app,
               NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser) != nil {
                Image(nsImage: FileIcons.icon(group.id, app: browser))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 38, height: 38)
                    .accessibilityHidden(true)
            } else {
                IconTile(symbol: group.symbol ?? tool.symbol, palette: palette, size: 38)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title).font(.headline)
                // Privacy's history frees little, so it says how many kinds of trace there are.
                Text(tool == .privacy && group.bytes == 0 ? Words.count(group.items.count, "item") : Words.size(group.bytes))
                    .font(.callout).monospacedDigit().foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent.opacity(0.16)) }
        }
        .contentShape(Rectangle())
        .onTapGesture { select(group.id) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { select(group.id) }
    }
}

/// The right-hand column: one kind of junk, and each thing of that kind.
private struct ItemsColumn: View {
    let model: AppModel
    let tool: Tool
    let group: ResultGroup
    let palette: TilePalette

    private var tickable: [ResultItem] { group.items.filter { $0.blockedBy == nil } }

    /// What the Select menu shows: how the group's ticks stand.
    private var selection: String {
        let ticked = tickable.filter { model.isChosen($0, in: tool) }
        if ticked.isEmpty { return "None" }
        if AppModel.keepsACopy(tool) { return ticked.count == tickable.count - 1 ? "All but One" : "Some" }
        if ticked.count == tickable.count { return "All" }
        if Set(ticked.map(\.id)) == Set(tickable.filter(\.selected).map(\.id)) { return "Recommended" }
        return "Some"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.title).font(.title2.weight(.semibold))
                    Text(group.description)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 16)
                HStack(spacing: 2) {
                    Text("Select:").font(.headline)
                    Menu(selection) {
                        if AppModel.keepsACopy(tool) {
                            ForEach(AppModel.Keeper.allCases) { keeper in
                                Button(keeper.rawValue) { model.keep(keeper, in: group, of: tool) }
                            }
                            Button("None") { model.choose(group, in: tool, false) }
                        } else {
                            Button("All") { model.choose(group, in: tool, true) }
                            Button("None") { model.choose(group, in: tool, false) }
                            Button("Recommended") { model.chooseRecommended(group, in: tool) }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .foregroundStyle(Theme.accentText)
                    .disabled(tickable.isEmpty)
                }
                .padding(.bottom, 8)
                LazyVStack(spacing: 0) {
                    ForEach(group.items) { item in
                        ItemRow(model: model, tool: tool, group: group, item: item)
                        if item.id != group.items.last?.id { Divider().padding(.leading, 82) }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
        }
    }
}

/// One thing a scan found.
private struct ItemRow: View {
    let model: AppModel
    let tool: Tool
    let group: ResultGroup
    let item: ResultItem
    @State private var explaining = false

    /// Under the name: for someone's own files, what to know about it or the folder it's in, since the name is the
    /// file's own; for anything else, where it is.
    private var place: String {
        if tool == .privacy { return item.note ?? Words.path(item.path) }
        guard Tool.clutter.contains(tool) || tool == .similarImages else { return Words.path(item.path) }
        return item.note ?? Words.path((item.path as NSString).deletingLastPathComponent)
    }

    var body: some View {
        HStack(spacing: 14) {
            Toggle(isOn: Binding(get: { model.isChosen(item, in: tool) }, set: { _ in model.toggle(item, in: tool) })) {
                Text(item.name)
            }
            .toggleStyle(TickBoxStyle())
            .disabled(item.blockedBy != nil)
            if tool == .similarImages {
                PictureThumbnail(path: item.path, size: 52)
            } else if let category = item.privacyCategory {
                IconTile(symbol: category.symbol, palette: .of(.privacy), size: 36)
                    .accessibilityHidden(true)
            } else {
                Image(nsImage: FileIcons.icon(item.path, app: item.app))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    .help(item.name)
                if let owner = item.blockedBy {
                    Text("Quit \(owner) to \(tool == .privacy ? "clear" : "clean") this").font(.caption).foregroundStyle(Theme.caution)
                } else if AppModel.keepsACopy(tool), model.keptCopy(in: group, of: tool)?.id == item.id,
                          group.items.contains(where: { model.isChosen($0, in: tool) }) {
                    Label(tool == .similarImages ? "This picture stays" : "This copy stays", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accentText)
                } else {
                    // A note reads as a sentence, so it wraps; a path loses its middle.
                    let isNote = place == item.note
                    Text(place)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(isNote ? 2 : 1)
                        .truncationMode(isNote ? .tail : .middle)
                        .fixedSize(horizontal: false, vertical: isNote)
                }
            }
            Spacer(minLength: 8)
            Button { explaining = true } label: {
                Image(systemName: "sparkle")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Theme.accent.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .help("What’s this?")
            .accessibilityLabel("What’s this?")
            .popover(isPresented: $explaining, arrowEdge: .trailing) {
                WhatsThis(model: model, tool: tool, group: group, item: item)
            }
            // Entries taken out of a database aren't measured.
            Text(tool == .privacy && item.bytes == 0 ? "" : Words.size(item.bytes))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 72, alignment: .trailing)
            Button { model.reveal(item.path) } label: {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
            }
            .buttonStyle(.plain)
            .help("Show in Finder")
            .accessibilityLabel("Show \(item.name) in Finder")
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(item, in: tool) }
        .contextMenu {
            Button("What’s This?") { explaining = true }
            Button("Show in Finder") { model.reveal(item.path) }
            Divider()
            Button("Never Offer This Again") { model.ignore(item, in: tool) }
        }
    }
}

/// What an item is, why it's offered, and what cleaning it does.
private struct WhatsThis: View {
    let model: AppModel
    let tool: Tool
    let group: ResultGroup
    let item: ResultItem
    /// Apple Intelligence's few sentences, once asked for.
    @State private var explained: String?
    @State private var explaining = false
    /// Why it couldn't explain, to try again.
    @State private var unexplained: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: FileIcons.icon(item.path, app: item.app))
                    .resizable()
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.headline).lineLimit(2)
                    Text(group.title).foregroundStyle(Theme.textSecondary)
                }
            }
            Text(item.privacyCategory?.description ?? group.description).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Where").foregroundStyle(Theme.textSecondary)
                    Text(Words.path(item.path)).lineLimit(3).textSelection(.enabled)
                }
                if tool == .privacy, let found = item.note {
                    GridRow {
                        Text("Found").foregroundStyle(Theme.textSecondary)
                        Text(item.bytes > 0 ? "\(found), \(Words.size(item.bytes))" : found)
                    }
                } else if tool != .privacy || item.bytes > 0 {
                    GridRow {
                        Text("Size").foregroundStyle(Theme.textSecondary)
                        Text("\(Words.size(item.bytes)) in \(Words.count(item.files, "file"))")
                    }
                }
                if let modified = item.modified {
                    GridRow {
                        Text("Changed").foregroundStyle(Theme.textSecondary)
                        Text(Words.ago(modified))
                    }
                }
                if let used = item.lastUsed {
                    GridRow {
                        Text("Last used").foregroundStyle(Theme.textSecondary)
                        Text(Words.ago(used))
                    }
                }
                GridRow {
                    Text("Cleaning").foregroundStyle(Theme.textSecondary)
                    Text(group.needsAdmin ? cleaning + " macOS asks for an administrator’s password first." : cleaning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
            if let owner = item.blockedBy {
                Label("\(owner) is open. Quit it to \(tool == .privacy ? "clear" : "clean") this.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(Theme.caution)
            }
            if OnDeviceExplainer.isAvailable { explanation }
            HStack {
                Button("Show in Finder") { model.reveal(item.path) }
                Spacer()
                Button("Never Offer This Again") { model.ignore(item, in: tool) }
            }
        }
        .padding(16)
        .frame(width: 360)
    }
}

extension WhatsThis {
    /// Asks the on-device model about it, only when the person asks.
    @ViewBuilder var explanation: some View {
        if let explained {
            VStack(alignment: .leading, spacing: 4) {
                Text(explained).fixedSize(horizontal: false, vertical: true)
                Label("Written on this Mac by Apple Intelligence, from what TidyPaws knows. It may be wrong.",
                      systemImage: "apple.intelligence")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.textSecondary.opacity(0.08)))
        } else {
            if let unexplained {
                Text("Apple Intelligence couldn’t explain this: \(unexplained)")
                    .font(.callout)
                    .foregroundStyle(Theme.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                explaining = true
                unexplained = nil
                let facts = OnDeviceExplainer.facts(item: item, group: group, tool: tool,
                                                    appName: item.app.flatMap(Self.appName), cleaning: cleaning)
                Task {
                    do { explained = try await OnDeviceExplainer.explain(facts) }
                    catch { unexplained = error.localizedDescription }
                    explaining = false
                }
            } label: {
                Label(explaining ? "Asking Apple Intelligence…" : unexplained == nil ? "Explain More" : "Try Again",
                      systemImage: "apple.intelligence")
            }
            .disabled(explaining)
            .help("Apple Intelligence explains it on this Mac. Nothing is sent anywhere.")
        }
    }

    /// An app's name, by bundle ID.
    static func appName(_ bundleID: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
            FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
        }
    }

    /// What cleaning does to it.
    var cleaning: String {
        if let category = item.privacyCategory { return category.clearing }
        return switch group.removal {
        case .delete: "Deletes it: apps make it again when they need it."
        case .trash: "Moves it to the Trash, where Activity can put it back."
        case .erase: "Erases it for good: it’s in the Trash already, and can’t be put back afterwards."
        case .command: "Its own tool removes it, with “\(group.command ?? "its own command")”. It can’t be put back."
        }
    }
}

/// A line across the top of the review, about something that needs attention.
private struct CardNote<Action: View>: View {
    let symbol: String
    let text: String
    @ViewBuilder var action: Action

    init(symbol: String, text: String, @ViewBuilder action: () -> Action = { EmptyView() }) {
        self.symbol = symbol
        self.text = text
        self.action = action()
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Theme.caution)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            action
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Theme.caution.opacity(0.1))
    }
}
