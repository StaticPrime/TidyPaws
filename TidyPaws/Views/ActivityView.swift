import SwiftUI
import TidyPawsKit

/// What TidyPaws has removed, kept only on this Mac, with Put Back for what went to the Trash.
struct ActivityView: View {
    let model: AppModel

    var body: some View {
        let page = model.activity
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .lastTextBaseline) {
                    Text("Activity")
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.onBackdrop)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Label("Kept on this Mac only", systemImage: "lock.fill")
                        .font(.callout)
                        .foregroundStyle(Theme.onBackdropSecondary)
                }
                HStack(alignment: .top, spacing: 16) {
                    freed(page.totals)
                    VStack(spacing: 16) {
                        tile("Waiting in the Trash", Words.size(page.totals.inTrash), symbol: "trash.fill",
                             note: page.totals.inTrash > 0 ? "Frees its space once the Trash is emptied." : "Nothing at the moment.")
                        tile("Clean-ups", page.totals.cleanups.formatted(), symbol: "sparkles",
                             note: page.entries.first.map { "Last one \(Words.ago($0.started).lowercased())." } ?? "None yet.")
                    }
                    .frame(maxWidth: 300)
                }
                Text("Recent Clean-ups")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.onBackdrop)
                    .padding(.top, 8)
                if page.entries.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "clock").font(.system(size: 30)).foregroundStyle(Theme.onBackdropSecondary)
                        Text("Nothing yet").font(.headline).foregroundStyle(Theme.onBackdrop)
                        Text("What TidyPaws cleans is listed here, on this Mac only.").foregroundStyle(Theme.onBackdropSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(32)
                    .backdropCard()
                } else {
                    ForEach(page.entries) { entry in EntryCard(model: model, entry: entry) }
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 22)
            .padding(.bottom, 30)
        }
    }

    /// Space freed in all, with this month's and a bar of what's freed against what's waiting in the Trash.
    private func freed(_ totals: ActivityTotals) -> some View {
        let whole = max(totals.freed + totals.inTrash, 1)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Space Freed").font(.title3).foregroundStyle(Theme.onBackdropSecondary)
            Text(Words.size(totals.freed))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.onBackdrop)
            if totals.freedThisMonth > 0 {
                Label("\(Words.size(totals.freedThisMonth)) this month", systemImage: "arrowtriangle.up.fill")
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(Theme.onBackdropAccent)
            } else {
                Text("Nothing freed yet this month").font(.headline).foregroundStyle(Theme.onBackdropSecondary)
            }
            Spacer(minLength: 18)
            GeometryReader { proxy in
                HStack(spacing: 3) {
                    if totals.freed > 0 {
                        Capsule()
                            .fill(LinearGradient(colors: [TilePalette.teal.top, TilePalette.teal.bottom],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(6, proxy.size.width * CGFloat(Double(totals.freed) / Double(whole))))
                    }
                    if totals.inTrash > 0 {
                        Capsule().fill(TilePalette.blue.top)
                    }
                }
            }
            .frame(height: 12)
            .padding(4)
            .background(Capsule().fill(.black.opacity(0.25)))
            .accessibilityHidden(true)
            HStack(spacing: 18) {
                key("Freed", Words.size(totals.freed), TilePalette.teal.top)
                key("In the Trash", Words.size(totals.inTrash), TilePalette.blue.top)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 252, alignment: .topLeading)
        .backdropCard()
    }

    private func key(_ title: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).foregroundStyle(Theme.onBackdropSecondary)
            Text(value).monospacedDigit().foregroundStyle(Theme.onBackdrop)
        }
        .font(.callout)
    }

    private func tile(_ title: String, _ value: String, symbol: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).foregroundStyle(Theme.onBackdropSecondary)
                Spacer()
                Image(systemName: symbol).foregroundStyle(Theme.onBackdropSecondary)
            }
            Text(value).font(.title.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.onBackdrop)
            Text(note).font(.callout).foregroundStyle(Theme.onBackdropSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .backdropCard()
    }
}

private struct EntryCard: View {
    let model: AppModel
    let entry: ActivityEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                IconTile(symbol: entry.tool.symbol, palette: .teal, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.tool.title).font(.headline).foregroundStyle(Theme.onBackdrop)
                    Text(entry.started.formatted(date: .abbreviated, time: .shortened))
                        .font(.callout)
                        .foregroundStyle(Theme.onBackdropSecondary)
                }
                Spacer()
                Text(summary).monospacedDigit().foregroundStyle(Theme.onBackdrop)
            }
            if entry.finished == nil {
                Label("This clean-up was cut short: TidyPaws closed before it was through.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(Theme.onBackdrop)
            }
            if !entry.skipped.isEmpty {
                Text(leftLine)
                    .font(.callout)
                    .foregroundStyle(Theme.onBackdropSecondary)
            }
            ForEach(entry.trashed) { item in
                HStack(spacing: 10) {
                    Image(systemName: "trash").foregroundStyle(Theme.onBackdropSecondary)
                    Text(Words.path(item.original))
                        .foregroundStyle(Theme.onBackdrop)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text(Words.size(item.bytes)).monospacedDigit().foregroundStyle(Theme.onBackdropSecondary)
                    if item.putBack != nil {
                        Text("Put back").foregroundStyle(Theme.onBackdropSecondary)
                    } else if item.gone {
                        Text("Emptied")
                            .foregroundStyle(Theme.onBackdropSecondary)
                            .help("It’s no longer in the Trash, so it can’t be put back.")
                    } else {
                        Button("Put Back") { model.putBack([item]) }.buttonStyle(PillButtonStyle())
                    }
                }
            }
        }
        .padding(18)
        .backdropCard(radius: 18)
    }

    /// What was left, or didn't run.
    private var leftLine: String {
        let first = entry.skipped[0]
        switch entry.tool {
        case .maintenance:
            return entry.skipped.count == 1 ? "\(first.path) didn’t run: \(first.reason)"
                : "\(Words.count(entry.skipped.count, "task")) didn’t run, such as \(first.path): \(first.reason)"
        case .localSnapshots:
            return "\(Words.count(entry.skipped.count, "snapshot")) left: \(first.reason)"
        case .updater:
            return entry.skipped.count == 1 ? "\(first.path) wasn’t updated here: \(first.reason)"
                : "\(Words.count(entry.skipped.count, "app")) weren’t updated here, such as \(first.path): \(first.reason)"
        default:
            return "\(Words.count(entry.skipped.count, "item")) left where \(entry.skipped.count == 1 ? "it was" : "they were")."
        }
    }

    private var summary: String {
        let done = max(entry.planned - entry.skipped.count, 0)
        switch entry.tool {
        case .maintenance: return done == 0 ? "Nothing run" : "\(Words.count(done, "task")) run"
        case .localSnapshots: return done == 0 ? "Nothing deleted" : "\(Words.count(done, "snapshot")) deleted"
        case .updater: return done == 0 ? "Nothing updated" : "\(Words.count(done, "app")) updated"
        case .privacy:
            // Entries taken out of a browser's history free little, so it says what was cleared.
            guard done > 0 else { return "Nothing cleared" }
            return "\(Words.count(done, "item")) cleared" + (entry.freed > 0 ? " · \(Words.size(entry.freed)) freed" : "")
        default: break
        }
        var parts: [String] = []
        if entry.freed > 0 { parts.append("\(Words.size(entry.freed)) freed") }
        if entry.trashedBytes > 0 { parts.append("\(Words.size(entry.trashedBytes)) to the Trash") }
        return parts.isEmpty ? "Nothing removed" : parts.joined(separator: " · ")
    }
}
