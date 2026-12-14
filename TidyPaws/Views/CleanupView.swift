import SwiftUI
import TidyPawsKit

/// A section whose tools scan together (Deep Clean, Tidy Up, Clutter and Privacy): what it does and a Scan button, then
/// the scan, what it found, the review to choose from, and what cleaning did. One Clean takes what's ticked in all of them.
struct CleanupView: View {
    let model: AppModel
    let page: AppModel.Page
    /// The Mac's own light or dark, for the review's panel.
    let colorScheme: ColorScheme

    var body: some View {
        Group {
            switch model.stage(page) {
            case .waking: WakingScene()
            case .landing: LandingScene(model: model, page: page)
            case let .working(work): WorkingScene(model: model, page: page, work: work)
            case let .problem(problem): ProblemScene(problem: problem)
            case let .found(found): FoundScene(model: model, page: page, found: found)
            case let .reviewing(found):
                ReviewView(model: model, found: found)
                    .environment(\.colorScheme, colorScheme)
            case let .cleaned(report): ReportScene(model: model, page: page, report: report)
            }
        }
        .transition(.opacity)
    }
}

/// While the window waits for TidyPaws Helper.
struct WakingScene: View {
    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Waking up TidyPaws Helper…").font(.title3).foregroundStyle(Theme.onBackdropSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What a section does, before it's run.
struct LandingScene: View {
    let model: AppModel
    let page: AppModel.Page

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 56) {
                PugDisc(size: 290)
                words
            }
            HStack(spacing: 36) {
                PugDisc(size: 210)
                words
            }
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                Text(page.title)
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onBackdrop)
                    .accessibilityAddTraits(.isHeader)
                Text(page.purpose)
                    .font(.title3)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if page == .deepClean, let health = model.snapshot?.health { HealthLine(verdict: health) }
            }
            if page == .privacy { PrivacyLanding() }
            // Two to a row, each saying what it's for when the pointer rests on it.
            let tools = page == .deepClean ? page.tools + [.backgroundItems, .uninstaller] : page == .privacy ? [] : page.tools
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 14) {
                ForEach(Array(stride(from: 0, to: tools.count, by: 2)), id: \.self) { start in
                    GridRow {
                        ForEach(tools[start ..< min(start + 2, tools.count)], id: \.self) { tool in
                            HStack(spacing: 12) {
                                IconTile(symbol: tool.symbol, palette: .of(tool), size: 30)
                                Text(tool.title).font(.headline).foregroundStyle(Theme.onBackdrop).fixedSize()
                            }
                            .help(tool.purpose)
                            .accessibilityElement(children: .combine)
                            .accessibilityHint(tool.purpose)
                        }
                    }
                }
            }
            if page == .clutter { ClutterScope(model: model) }
            HStack(alignment: .top, spacing: 14) {
                IconTile(symbol: "hand.raised.fill", palette: .blue, size: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Nothing goes until you say").font(.headline).foregroundStyle(Theme.onBackdrop)
                    Text(page == .clutter
                         ? "TidyPaws only looks. You choose what goes to the Trash, and it checks each thing again just before it goes."
                         : page == .privacy
                         ? "TidyPaws only looks. You choose what to clear, each browser has to be quit first, and it checks each thing again just before it goes."
                         : page == .deepClean
                         ? "TidyPaws only looks. Clean takes what’s ticked, which to begin with is only what apps make again by themselves, and it checks each thing again just before it goes."
                         : "TidyPaws only looks. You choose what to clean, and it checks each thing again just before it goes.")
                        .font(.callout)
                        .foregroundStyle(Theme.onBackdropSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 12) {
                PawButton("Scan") { model.scan(page) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel("Scan for \(Words.list(page.tools.map(\.title)))")
                if let access = model.snapshot?.access, !access.fullDiskAccess {
                    Button { model.showsFullDiskAccess = true } label: {
                        Label("Give Full Disk Access…", systemImage: "lock.fill")
                    }
                    .buttonStyle(PillButtonStyle())
                    .help("TidyPaws can’t see everything without it")
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: 420, alignment: .leading)
    }
}

/// A scan or a clean-up under way, with a trail of the tools it takes in turn.
struct WorkingScene: View {
    let model: AppModel
    let page: AppModel.Page
    let work: WorkProgress

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 16)
            PugDisc(size: 220, busy: true)
                .padding(.bottom, 14)
            Text(work.kind == .scanning ? Self.looking(page) : "Tidying up…")
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.onBackdrop)
            ToolTrail(work: work)
                .padding(.vertical, 6)
            Text(work.current.isEmpty ? " " : Words.path(work.current))
                .font(.callout)
                .foregroundStyle(Theme.onBackdropSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 600)
            Text(work.kind == .scanning
                 ? "\([.uninstaller, .spaceMap, .cloudFolders].contains(work.tool) ? "Measured" : "Found") so far: \(Words.size(work.bytes))"
                 : "Freed so far: \(Words.size(work.bytes))")
                .font(.system(.headline, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.onBackdrop)
            PawButton(work.stopping ? "Stopping…" : "Stop", symbol: "stop.fill", look: .frosted) { model.stop() }
                .disabled(work.stopping)
                .keyboardShortcut(.cancelAction)
                .padding(.top, 10)
            Spacer(minLength: 16)
        }
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { SceneTitle(page.title) }
    }

    static func looking(_ page: AppModel.Page) -> String {
        switch page {
        case .applications: "Looking at your apps…"
        case .spaceMap: "Measuring…"
        case .cloudFolders: "Measuring your cloud folders…"
        default: "Sniffing around…"
        }
    }
}

/// The tools a scan or clean-up takes in turn: those done ticked off, the one at work lit up, the rest waiting.
private struct ToolTrail: View {
    let work: WorkProgress

    private var at: Int { work.tools.firstIndex(of: work.tool) ?? 0 }

    var body: some View {
        // Every tool named when there's room, else just the one at work.
        ViewThatFits(in: .horizontal) {
            trail(named: { _ in true })
            trail(named: { $0 == at })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(work.tools.count > 1 ? "\(work.tool.title), \(at + 1) of \(work.tools.count)" : work.tool.title)
    }

    private func trail(named: @escaping (Int) -> Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(work.tools.enumerated()), id: \.element) { index, tool in
                if index > 0 {
                    Image(systemName: "pawprint.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(index <= at ? 0.7 : 0.25))
                        .rotationEffect(.degrees(index.isMultiple(of: 2) ? 12 : -12))
                }
                chip(tool, index: index, named: named(index))
            }
        }
        .fixedSize()
    }

    private func chip(_ tool: Tool, index: Int, named: Bool) -> some View {
        let done = index < at
        let current = index == at
        return HStack(spacing: 7) {
            if done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                IconTile(symbol: tool.symbol, palette: .of(tool), size: 20)
                    .opacity(current ? 1 : 0.55)
            }
            if named {
                Text(tool.title)
                    .font(.callout.weight(current ? .semibold : .regular))
                    .foregroundStyle(current ? Theme.onBackdrop : Theme.onBackdropSecondary)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, named ? 11 : 6)
        .padding(.vertical, 5)
        .background {
            if current {
                Capsule().fill(.white.opacity(0.2))
                Capsule().strokeBorder(.white.opacity(0.45))
            } else {
                Capsule().fill(.white.opacity(done ? 0.1 : 0.04))
            }
        }
        .help(tool.title)
    }
}

/// What a scan found, in brief: how much in all, with Clean beside it, then a card for each tool.
private struct FoundScene: View {
    let model: AppModel
    let page: AppModel.Page
    let found: [ToolResults]

    /// Each file once, though two tools found it.
    private var bytes: Int64 {
        AppModel.bytesTogether(found.flatMap { results in results.groups.flatMap(\.items).map { (results.tool, $0) } })
    }
    private var tools: [Tool] { found.map(\.tool) }
    private var cards: [ToolResults] { found.filter { !$0.groups.isEmpty } }
    private var nothingFound: [Tool] { found.filter(\.groups.isEmpty).map(\.tool) }

    var body: some View {
        if cards.isEmpty {
            TidyScene(model: model, page: page)
        } else {
            // All of it at once when there's room, else scrolling.
            ViewThatFits(in: .vertical) {
                summary
                    .frame(maxHeight: .infinity)
                ScrollView { summary }
                    .scrollIndicators(.automatic)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { SceneTitle(page.title) }
            .overlay(alignment: .topLeading) {
                Button { model.dismiss(page) } label: {
                    Label("Start Over", systemImage: "arrow.counterclockwise")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.onBackdrop)
                }
                .buttonStyle(.plain)
                .help("Close these results and go back to the start")
                .padding(.leading, 16)
                .padding(.top, 6)
                .ignoresSafeArea(edges: .top)
            }
        }
    }

    private var summary: some View {
        let ticked = model.chosenBytes(tools)
        // Two by two for four, else up to three across.
        let columns = cards.count == 4 ? 2 : min(cards.count, 3)
        return VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("TidyPaws found")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(Theme.onBackdropSecondary)
                    Text(Words.size(bytes))
                        .font(.system(size: 58, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.onBackdrop)
                        .accessibilityAddTraits(.isHeader)
                    Text(page == .privacy ? privacySummary(ticked)
                         : ticked == 0 ? "to look over in \(Words.count(cards.count, "tool")). Nothing has been removed, and nothing is ticked yet."
                         : page == .clutter ? "to look over in \(Words.count(cards.count, "tool")). Nothing has been removed yet, and only unfinished downloads and second copies of downloads are ticked."
                         : page == .deepClean && model.chosenBytes(.downloads) > 0
                         ? "to look over in \(Words.count(cards.count, "tool")). Nothing has been removed yet. Only what apps make again by themselves is ticked, and unfinished downloads and second copies of downloads, which go to the Trash."
                         : "to look over in \(Words.count(cards.count, "tool")). Nothing has been removed yet, and only what apps make again by themselves is ticked.")
                        .foregroundStyle(Theme.onBackdropSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        PawButton(Words.cleaning(tools, ticked)) { model.confirm(tools) }
                            .keyboardShortcut(.defaultAction)
                            .disabled(model.chosenItems(tools).isEmpty || model.snapshot?.work != nil)
                            .accessibilityLabel(ticked == 0 ? Words.cleaning(tools, 0) : "\(Words.cleaning(tools, 0)): the \(Words.size(ticked)) that’s ticked")
                        Button("Review Everything") { model.review(found) }
                            .buttonStyle(PillButtonStyle())
                            .controlSize(.large)
                    }
                    .padding(.top, 10)
                }
                Spacer(minLength: 0)
                PugDisc(size: 170)
            }
            notes
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns), spacing: 14) {
                ForEach(cards, id: \.tool) { results in
                    ToolCard(model: model, results: results) { model.review(found, at: results.tool) }
                }
            }
            if !nothingFound.isEmpty {
                Text("Nothing to clean in \(Words.list(nothingFound.map(\.title))).")
                    .font(.callout)
                    .foregroundStyle(Theme.onBackdropSecondary)
            }
            if page == .deepClean { DeepCleanCards(model: model) }
        }
        .frame(maxWidth: 860)
        .padding(.horizontal, 36)
        .padding(.top, 40)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity)
    }

    /// What Privacy found, in brief: where, and what's ticked.
    private func privacySummary(_ ticked: Int64) -> String {
        let places = PrivacyResults.places(found.flatMap(\.groups))
        let start = places.isEmpty ? "" : "in \(Words.list(places)). "
        return start + (ticked == 0 && model.chosenItems(.privacy).isEmpty
            ? "Nothing has been cleared, and nothing is ticked yet."
            : "Nothing has been cleared yet. Everything is ticked except what you may want to keep, and anything of a browser that’s open.")
    }

    /// Said once for all the tools, rather than once each.
    @ViewBuilder private var notes: some View {
        if found.contains(where: \.isPartial) {
            BackdropNote(symbol: "pause.circle.fill", text: "The scan was stopped before it was through, so there may be more.")
        }
        let unreadable = Set(found.flatMap(\.unreadable)).count
        if unreadable > 0 {
            BackdropNote(symbol: "lock.fill",
                         text: "TidyPaws couldn’t look in \(Words.count(unreadable, "folder")). Give it Full Disk Access to see everything.") {
                Button("Full Disk Access…") { model.showsFullDiskAccess = true }.buttonStyle(PillButtonStyle())
            }
        }
    }
}

/// One tool's finds on the summary: how much, of what kinds, how much is ticked, and Review.
private struct ToolCard: View {
    let model: AppModel
    let results: ToolResults
    let review: () -> Void

    private var tool: Tool { results.tool }

    var body: some View {
        let ticked = model.chosenBytes(tool)
        // Privacy's history frees little, so it says how many things are ticked.
        let tickedText = tool == .privacy
            ? (model.chosenItems(tool).isEmpty ? "Nothing ticked" : "\(Words.count(model.chosenItems(tool).count, "item")) ticked")
            : ticked == 0 ? "Nothing ticked" : "\(Words.size(ticked)) ticked"
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: tool.symbol, palette: .of(tool), size: 40)
                VStack(alignment: .leading, spacing: 0) {
                    Text(tool.title).font(.headline).foregroundStyle(Theme.onBackdrop)
                    Text(Words.size(results.bytes))
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.onBackdrop)
                }
                Spacer(minLength: 0)
            }
            Text(kinds)
                .font(.callout)
                .foregroundStyle(Theme.onBackdropSecondary)
                .lineLimit(2, reservesSpace: true)
            HStack(spacing: 10) {
                Text(tickedText)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.onBackdrop)
                Spacer(minLength: 0)
                Button("Review", action: review)
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel("Review \(tool.title)")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .backdropCard(radius: 20)
        .help(tool.purpose)
    }

    /// Its kinds of junk, biggest first: "App caches, App logs and 2 more".
    private var kinds: String {
        let titles = results.groups.sorted { $0.bytes > $1.bytes }.map(\.title)
        if titles.count <= 3 { return Words.list(titles) }
        return titles.prefix(2).joined(separator: ", ") + " and \(titles.count - 2) more"
    }
}

/// A scan that found nothing.
private struct TidyScene: View {
    let model: AppModel
    let page: AppModel.Page

    var body: some View {
        // In the middle, or scrolling when Deep Clean's cards make it taller than the window.
        GeometryReader { proxy in
            ScrollView {
                content.frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .overlay(alignment: .top) { SceneTitle(page.title) }
    }

    private var content: some View {
        VStack(spacing: 14) {
            PugDisc(size: page == .deepClean ? 180 : 240)
                .padding(.bottom, 12)
            Text("Your Mac is tidy")
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.onBackdrop)
            Text("TidyPaws found nothing to clean.")
                .font(.title3)
                .foregroundStyle(Theme.onBackdropSecondary)
            HStack(spacing: 10) {
                Button("Done") { model.dismiss(page) }.buttonStyle(PillButtonStyle(prominent: true))
                Button("Scan Again") { model.scan(page) }.buttonStyle(PillButtonStyle())
            }
            .padding(.top, 10)
            if page == .deepClean {
                DeepCleanCards(model: model)
                    .frame(maxWidth: 720)
                    .padding(.top, 20)
            }
        }
        .padding(36)
    }
}

/// What a clean-up did.
struct ReportScene: View {
    let model: AppModel
    let page: AppModel.Page
    let report: CleanReport

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                PugDisc(size: 220)
                    .padding(.top, 34)
                    .padding(.bottom, 10)
                Text(headline)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onBackdrop)
                    .multilineTextAlignment(.center)
                VStack(spacing: 4) {
                    if report.trashedItems > 0 {
                        Text("\(Words.size(report.trashedBytes)) went to the Trash, which frees its space once the Trash is emptied.")
                    }
                    if let cleared = report.cleared, cleared > 0 {
                        Text("\(Words.count(cleared, "item")) cleared for good.")
                    }
                    if report.removedFiles > 0 {
                        Text("\(Words.count(report.removedFiles, "file")) removed.")
                    }
                }
                .font(.title3)
                .foregroundStyle(Theme.onBackdropSecondary)
                .multilineTextAlignment(.center)
                if !report.skipped.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(Words.count(report.skipped.count, "item")) left where \(report.skipped.count == 1 ? "it was" : "they were")")
                            .font(.headline)
                            .foregroundStyle(Theme.onBackdrop)
                        ForEach(Array(report.skipped.enumerated()), id: \.offset) { _, skip in
                            VStack(alignment: .leading, spacing: 2) {
                                Text((skip.path as NSString).lastPathComponent)
                                    .foregroundStyle(Theme.onBackdrop)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(skip.reason).font(.callout).foregroundStyle(Theme.onBackdropSecondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                    .backdropCard(radius: 18)
                    .frame(maxWidth: 560)
                    .padding(.top, 6)
                }
                HStack(spacing: 10) {
                    Button("Done") { model.dismiss(page) }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .keyboardShortcut(.defaultAction)
                    Button("Scan Again") { model.scan(page) }.buttonStyle(PillButtonStyle())
                }
                .padding(.top, 10)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 36)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.automatic)
        .overlay(alignment: .top) { SceneTitle(page.title) }
    }

    private var headline: String {
        if let cleared = report.cleared {
            if cleared == 0 { return "Nothing was cleared" }
            return report.freed > 0 ? "Cleared, and \(Words.size(report.freed)) freed" : "Cleared"
        }
        if report.freed > 0 { return "TidyPaws freed \(Words.size(report.freed))" }
        if report.trashedItems > 0 { return "Moved to the Trash" }
        return "Nothing was removed"
    }
}

/// When the rules can't be read, nothing is cleaned.
private struct ProblemScene: View {
    let problem: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 44))
                .foregroundStyle(Theme.onBackdropCaution)
            Text("TidyPaws can’t clean just now")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.onBackdrop)
            Text(problem)
                .font(.title3)
                .foregroundStyle(Theme.onBackdropSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
        }
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Asks before anything's removed, saying what's deleted, what goes to the Trash, and what's erased for good.
struct ConfirmCleanSheet: View {
    let model: AppModel
    let cleanUp: AppModel.CleanUp
    @Environment(\.dismiss) private var dismiss

    /// How many of the ticked items each way of removing takes.
    private var counts: [Rule.Removal: Int] {
        var counts: [Rule.Removal: Int] = [:]
        for tool in cleanUp.tools {
            let groups = model.results[tool]?.groups ?? []
            for item in model.chosenItems(tool) {
                guard let removal = groups.first(where: { $0.items.contains { $0.id == item.id } })?.removal else { continue }
                counts[removal, default: 0] += 1
            }
        }
        return counts
    }

    /// How many of the ticked items need an administrator's password.
    private var needingPassword: Int {
        cleanUp.tools.reduce(0) { total, tool in
            let groups = model.results[tool]?.groups ?? []
            return total + model.chosenItems(tool).filter { item in
                groups.first { $0.items.contains { $0.id == item.id } }?.needsAdmin == true
            }.count
        }
    }

    /// The tools' own commands that remove some of the ticked items.
    private var commands: [String] {
        var commands: [String] = []
        for tool in cleanUp.tools {
            let groups = model.results[tool]?.groups ?? []
            for item in model.chosenItems(tool) {
                guard let command = groups.first(where: { $0.items.contains { $0.id == item.id } })?.command,
                      !commands.contains(command) else { continue }
                commands.append(command)
            }
        }
        return commands
    }

    var body: some View {
        if cleanUp.sharesSpace { sharing } else if cleanUp.tools == [.privacy] { clearing } else { cleaning }
    }

    /// Privacy: what's cleared can't be put back, and each browser has to be quit.
    private var clearing: some View {
        let items = model.chosenItems(.privacy)
        let ids = Set(items.map(\.id))
        let places = PrivacyResults.places((model.results[.privacy]?.groups ?? []).filter { $0.items.contains { ids.contains($0.id) } })
        let categories = Set(items.compactMap { PrivacyCategory(item: $0.id) })
        let cookies: Set<PrivacyCategory> = [.safariCookies, .chromiumCookies, .firefoxCookies]
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Pug(size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Clear \(Words.count(items.count, "item"))?").font(.title2.bold())
                    Text("From \(Words.list(places)).")
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Label("What’s cleared is deleted for good, or taken out of the browser’s own records. It can’t be put back.",
                  systemImage: "trash.slash")
                .fixedSize(horizontal: false, vertical: true)
            if !categories.isDisjoint(with: cookies) {
                Label("Clearing cookies signs you out of websites.", systemImage: "person.crop.circle.badge.xmark")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if categories.contains(.finderRecents) {
                Label("Finder restarts to forget its recent folders.", systemImage: "folder")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Each browser has to be quit. One that’s open when its turn comes is left as it is. Passwords, autofill, bookmarks, extensions and open tabs are never touched.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Clear") { model.clean(cleanUp) }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.snapshot?.work != nil)
            }
        }
        .labelStyle(SheetLineStyle())
        .padding(24)
        .frame(width: 480)
    }

    /// Keep Both, Free the Space: nothing goes anywhere.
    private var sharing: some View {
        let items = model.chosenItems(.duplicates)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Pug(size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Free \(Words.size(model.chosenBytes(.duplicates))) and keep every copy?").font(.title2.bold())
                    Text(items.count == 1 ? "1 copy of a file you’re keeping." : "\(items.count.formatted()) copies of files you’re keeping.")
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Label("Each copy you ticked stays where it is, with its name, tags and dates, but shares its bytes with the copy that isn’t ticked. The space is free straight away, and nothing goes to the Trash.",
                  systemImage: "square.on.square")
                .fixedSize(horizontal: false, vertical: true)
            Label("If you change one of the copies later, only what changes takes space again; the other copy isn’t touched.",
                  systemImage: "pencil.line")
                .fixedSize(horizontal: false, vertical: true)
            Label("This works only for copies on the same APFS disk, outside cloud folders. Any other copy is left as it is.",
                  systemImage: "internaldrive")
                .fixedSize(horizontal: false, vertical: true)
            Text("Each copy is compared byte for byte just before. Anything that changed since the scan is left.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Free the Space") { model.clean(cleanUp) }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.snapshot?.work != nil)
            }
        }
        .labelStyle(SheetLineStyle())
        .padding(24)
        .frame(width: 480)
    }

    private var cleaning: some View {
        // A file two tools found is one item.
        let items = AppModel.together(cleanUp.tools.flatMap { tool in model.chosenItems(tool).map { (tool, $0) } })
        let counts = counts
        let verb = Words.cleaning(cleanUp.tools, 0)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Pug(size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verb == "Clean" ? "Clean \(Words.size(model.chosenBytes(cleanUp.tools)))?"
                         : "Move \(Words.size(model.chosenBytes(cleanUp.tools))) to the Trash?").font(.title2.bold())
                    Text("\(Words.count(items.count, "item")) from \(Words.list(cleanUp.tools.filter { !model.chosenItems($0).isEmpty }.map(\.title))).")
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let deleted = counts[.delete] {
                Label("\(Words.count(deleted, "item")) will be deleted rather than moved to the Trash: apps make them again when they need them.",
                      systemImage: "trash.slash")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let trashed = counts[.trash] {
                Label("\(Words.count(trashed, "item")) will go to the Trash. Activity can put them back.", systemImage: "trash")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let byTools = counts[.command] {
                Label("\(Words.count(byTools, "item")) will be removed by the tool they belong to, with "
                    + "\(Words.list(commands.map { "“\($0)”" })). They can’t be put back.",
                      systemImage: "hammer")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if needingPassword > 0 {
                Label("macOS will ask for an administrator’s password once, for the \(Words.count(needingPassword, "item")) "
                    + "it keeps for everyone who uses this Mac.", systemImage: "lock.fill")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let erased = counts[.erase] {
                Label("\(Words.count(erased, "item")) in the Trash will be erased for good. This can’t be undone.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if cleanUp.tools.contains(where: AppModel.keepsACopy) {
                Label("A copy goes only if the copy you keep is still there with exactly the same bytes, compared byte for byte.",
                      systemImage: "doc.on.doc")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(verb == "Clean" ? "Each item is checked again just before it goes. Anything that changed, or whose app has opened since, is left."
                 : "Each item is checked again just before it goes. Anything that changed since the scan is left.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(verb) { model.clean(cleanUp) }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.snapshot?.work != nil)
            }
        }
        .labelStyle(SheetLineStyle())
        .padding(24)
        .frame(width: 480)
    }
}

/// A line in a sheet with its symbol in a column of its own, so the lines' words start in line however wide each
/// symbol is.
struct SheetLineStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.frame(width: 22)
            configuration.title
        }
    }
}
