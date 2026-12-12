import SwiftUI
import TidyPawsKit

/// Every tool in one place, by section, with the ones starred kept at the top. Each opens where it lives, at what it
/// last found; Screen Cleaning, which isn't part of any section, starts from here.
struct ToolsView: View {
    @Bindable var model: AppModel
    /// The starred tools, by id, in the order they were starred.
    @AppStorage("favoriteTools") private var favoriteList = ""
    #if DEBUG
    /// For `-TPSnapshots`: tools to draw starred, leaving the person's own alone.
    static var sampleFavorites: String?
    #endif

    private static let sections: [(title: String, entries: [ToolEntry])] = [
        ("Cleanup", Tool.cleanup.map(ToolEntry.tool)),
        ("Speed", Tool.speed.map(ToolEntry.tool)),
        ("Applications", [.tool(.uninstaller), .tool(.leftovers), .tool(.updater)]),
        ("Clutter", Tool.clutter.map(ToolEntry.tool)),
        ("Disk Space", [.tool(.spaceMap), .tool(.cloudFolders)]),
        ("Privacy", [.tool(.privacy)]),
        ("Extras", [.screenCleaning]),
    ]

    var body: some View {
        let shown = Self.sections.compactMap { section -> (title: String, entries: [ToolEntry])? in
            let entries = section.entries.filter { matches($0, in: section.title) }
            return entries.isEmpty ? nil : (section.title, entries)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if model.toolsSearch.isEmpty, !favorites.isEmpty { group("Favorites", favorites) }
                ForEach(shown, id: \.title) { shown in group(shown.title, shown.entries) }
                if shown.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").font(.system(size: 30))
                            .foregroundStyle(Theme.onBackdropSecondary)
                        Text("No tools match “\(model.toolsSearch)”").font(.headline).foregroundStyle(Theme.onBackdrop)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(32)
                    .backdropCard()
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 22)
            .padding(.bottom, 30)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text("Tools")
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onBackdrop)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 20)
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.onBackdropSecondary)
                    TextField("Search Tools", text: $model.toolsSearch, prompt: Text("Search Tools").foregroundStyle(.white.opacity(0.6)))
                        .textFieldStyle(.plain)
                        .foregroundStyle(Theme.onBackdrop)
                    if !model.toolsSearch.isEmpty {
                        Button { model.toolsSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.onBackdropSecondary)
                            .accessibilityLabel("Clear Search")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(width: 240)
                .backdropCard(radius: 10)
            }
            Text(AppModel.Page.tools.purpose)
                .font(.title3)
                .foregroundStyle(Theme.onBackdropSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func group(_ title: String, _ entries: [ToolEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.onBackdrop)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 14, alignment: .top)], spacing: 14) {
                ForEach(entries) { tile($0) }
            }
        }
    }

    private func tile(_ entry: ToolEntry) -> some View {
        let starred = favoriteIDs.contains(entry.id)
        let last = entry.tool.flatMap(model.lastLook)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button { open(entry) } label: {
            HStack(alignment: .top, spacing: 14) {
                IconTile(symbol: entry.symbol, palette: entry.palette, size: 42)
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.title).font(.headline).foregroundStyle(Theme.onBackdrop)
                    Text(entry.purpose)
                        .font(.callout)
                        .foregroundStyle(Theme.onBackdropSecondary)
                        .lineLimit(3, reservesSpace: true)
                    // Kept even when there's nothing to say, so tiles side by side are as tall as each other.
                    Label(last ?? " ", systemImage: "clock")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.onBackdropSecondary)
                        .lineLimit(1)
                        .opacity(last == nil ? 0 : 1)
                        .accessibilityHidden(last == nil)
                }
                Spacer(minLength: 22)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .backdropCard(radius: 18)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button { toggle(entry) } label: {
                Image(systemName: starred ? "star.fill" : "star")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(starred ? Theme.onBackdropCaution : Theme.onBackdropSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(8)
            .help(starred ? "Remove from Favorites" : "Add to Favorites")
            .accessibilityLabel(starred ? "Remove \(entry.title) from Favorites" : "Add \(entry.title) to Favorites")
        }
        .contextMenu {
            Button(entry == .screenCleaning ? "Start…" : "Open") { open(entry) }
            Button(starred ? "Remove from Favorites" : "Add to Favorites") { toggle(entry) }
        }
        .accessibilityHint(entry.purpose)
    }

    // MARK: Favorites and search

    private var favoriteIDs: [String] {
        #if DEBUG
        if let sample = Self.sampleFavorites { return sample.split(separator: ",").map(String.init) }
        #endif
        return favoriteList.split(separator: ",").map(String.init)
    }

    private var favorites: [ToolEntry] { favoriteIDs.compactMap(ToolEntry.init(id:)) }

    private func toggle(_ entry: ToolEntry) {
        var ids = favoriteIDs
        if let index = ids.firstIndex(of: entry.id) { ids.remove(at: index) } else { ids.append(entry.id) }
        favoriteList = ids.joined(separator: ",")
    }

    private func matches(_ entry: ToolEntry, in section: String) -> Bool {
        let words = model.toolsSearch.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return true }
        return [entry.title, entry.purpose, section].contains { $0.localizedStandardContains(words) }
    }

    private func open(_ entry: ToolEntry) {
        switch entry {
        case let .tool(tool): model.open(tool)
        case .screenCleaning: model.confirmingScreenCleaning = true
        }
    }
}

/// A tile on Tools: one of TidyPaws' tools, or Screen Cleaning.
enum ToolEntry: Hashable, Identifiable {
    case tool(Tool)
    case screenCleaning

    init?(id: String) {
        if id == "screenCleaning" {
            self = .screenCleaning
        } else if let tool = Tool(rawValue: id) {
            self = .tool(tool)
        } else {
            return nil
        }
    }

    var id: String {
        switch self {
        case let .tool(tool): tool.rawValue
        case .screenCleaning: "screenCleaning"
        }
    }

    var tool: Tool? {
        if case let .tool(tool) = self { tool } else { nil }
    }

    var title: String { tool?.title ?? "Screen Cleaning" }

    var purpose: String {
        tool?.purpose ?? "Turns every screen black and has the keyboard and trackpad do nothing for a while, so you can wipe them."
    }

    var symbol: String { tool?.symbol ?? "sparkles" }

    var palette: TilePalette { tool.map(TilePalette.of) ?? .violet }
}
