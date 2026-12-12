import SwiftUI
import TidyPawsKit

/// Every tool in one place, by section, with the ones starred kept at the top. Each opens where it lives, at what it
/// last found.
struct ToolsView: View {
    @Bindable var model: AppModel
    /// The starred tools, by id, in the order they were starred.
    @AppStorage("favoriteTools") private var favoriteList = ""
    #if DEBUG
    /// For `-TPSnapshots`: tools to draw starred, leaving the person's own alone.
    static var sampleFavorites: String?
    #endif

    private static let sections: [(title: String, tools: [Tool])] = [
        ("Tidy Up", Tool.tidyUp),
        ("Speed", Tool.speed),
        ("Applications", [.uninstaller, .leftovers, .updater]),
        ("Clutter", Tool.clutter),
        ("Disk Space", [.spaceMap, .cloudFolders]),
        ("Privacy", [.privacy]),
    ]

    var body: some View {
        let shown = Self.sections.compactMap { section -> (title: String, tools: [Tool])? in
            let tools = section.tools.filter { matches($0, in: section.title) }
            return tools.isEmpty ? nil : (section.title, tools)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if model.toolsSearch.isEmpty, !favorites.isEmpty { group("Favorites", favorites) }
                ForEach(shown, id: \.title) { shown in group(shown.title, shown.tools) }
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

    private func group(_ title: String, _ tools: [Tool]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.onBackdrop)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 14, alignment: .top)], spacing: 14) {
                ForEach(tools) { tile($0) }
            }
        }
    }

    private func tile(_ tool: Tool) -> some View {
        let starred = favoriteIDs.contains(tool.rawValue)
        let last = model.lastLook(tool)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button { model.open(tool) } label: {
            HStack(alignment: .top, spacing: 14) {
                IconTile(symbol: tool.symbol, palette: TilePalette.of(tool), size: 42)
                VStack(alignment: .leading, spacing: 5) {
                    Text(tool.title).font(.headline).foregroundStyle(Theme.onBackdrop)
                    Text(tool.purpose)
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
            Button { toggle(tool) } label: {
                Image(systemName: starred ? "star.fill" : "star")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(starred ? Theme.onBackdropCaution : Theme.onBackdropSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(8)
            .help(starred ? "Remove from Favorites" : "Add to Favorites")
            .accessibilityLabel(starred ? "Remove \(tool.title) from Favorites" : "Add \(tool.title) to Favorites")
        }
        .contextMenu {
            Button("Open") { model.open(tool) }
            Button(starred ? "Remove from Favorites" : "Add to Favorites") { toggle(tool) }
        }
        .accessibilityHint(tool.purpose)
    }

    // MARK: Favorites and search

    private var favoriteIDs: [String] {
        #if DEBUG
        if let sample = Self.sampleFavorites { return sample.split(separator: ",").map(String.init) }
        #endif
        return favoriteList.split(separator: ",").map(String.init)
    }

    private var favorites: [Tool] { favoriteIDs.compactMap(Tool.init(rawValue:)) }

    /// Saves the stars again without any that no longer name a tool, such as Screen Cleaning's.
    private func toggle(_ tool: Tool) {
        var ids = favorites.map(\.rawValue)
        if let index = ids.firstIndex(of: tool.rawValue) { ids.remove(at: index) } else { ids.append(tool.rawValue) }
        favoriteList = ids.joined(separator: ",")
    }

    private func matches(_ tool: Tool, in section: String) -> Bool {
        let words = model.toolsSearch.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return true }
        return [tool.title, tool.purpose, section].contains { $0.localizedStandardContains(words) }
    }
}
