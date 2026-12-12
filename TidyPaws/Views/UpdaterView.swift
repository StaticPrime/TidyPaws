import SwiftUI
import TidyPawsKit

/// The Updater, in Applications: every app with a newer version, where it comes from and what's new, to update one at
/// a time or all together. TidyPaws downloads only what its developer or Homebrew published, checks it, and swaps the
/// new copy in while the app is closed, or hands its installer to Installer; the App Store and apps that update
/// themselves are only opened.
struct UpdaterPanel: View {
    let model: AppModel

    private var checking: WorkProgress? {
        guard let work = model.snapshot?.work, work.tool == .updater else { return nil }
        return work
    }

    var body: some View {
        VStack(spacing: 0) {
            if let checking { UpdaterProgress(model: model, work: checking) }
            notes
            if let updates = model.appUpdates {
                if updates.candidates.isEmpty, updates.appStoreApps.isEmpty {
                    upToDate(updates)
                } else {
                    list(updates)
                }
            } else if checking == nil {
                ContentUnavailableView {
                    Label("Not Checked Yet", systemImage: Tool.updater.symbol)
                } description: {
                    Text(model.settings.asksAppStore
                         ? "TidyPaws asks each app’s developer, and Homebrew’s list of apps, for newer versions, and Apple about your apps from the App Store. Nothing else about your Mac is sent."
                         : "TidyPaws asks each app’s developer, and Homebrew’s list of apps, for newer versions. Nothing about your Mac is sent.")
                } actions: {
                    Button("Check for Updates") { model.checkAppUpdates() }
                }
                .frame(maxHeight: .infinity)
            } else {
                Spacer()
            }
            if let updates = model.appUpdates, !updates.installable.isEmpty {
                Divider()
                bar(updates)
            }
        }
        .sheet(item: Binding(get: { model.confirmingUpdates }, set: { model.confirmingUpdates = $0 })) { batch in
            ConfirmUpdatesSheet(model: model, batch: batch)
        }
    }

    @ViewBuilder private var notes: some View {
        let outcomes = model.updateOutcomes.values.sorted { $0.appPath < $1.appPath }
        let updated = outcomes.filter { $0.problem == nil && $0.version != nil }
        if !updated.isEmpty {
            PanelNote(symbol: "checkmark.circle",
                      text: "Updated " + Words.list(updated.map { "\(UpdateWords.name($0.appPath)) to \($0.version ?? "")" })
                          + (updated.count == 1 ? ". The old copy is in the Trash." : ". The old copies are in the Trash."),
                      color: Theme.accentText)
        }
        // Updates handed to Installer, which finishes them.
        let handed = outcomes.filter { outcome in
            outcome.problem == nil && outcome.version == nil && model.appUpdates?.candidate(outcome.appPath)?.installsPackage == true
        }
        if !handed.isEmpty {
            PanelNote(symbol: "shippingbox",
                      text: "Installer is open for " + Words.list(handed.map { UpdateWords.name($0.appPath) })
                          + ". Finish there, then check again.",
                      color: Theme.accentText)
        }
        if let problem = model.appUpdates?.catalogProblem {
            PanelNote(symbol: "wifi.exclamationmark", text: problem)
        }
        if let problem = model.appUpdates?.appStore?.problem {
            PanelNote(symbol: "wifi.exclamationmark", text: problem)
        }
        if let updates = model.appUpdates, updates.isPartial {
            PanelNote(symbol: "pause.circle", text: "The check was stopped before it was through, so some updates may be missing.")
        }
    }

    private func upToDate(_ updates: AppUpdates) -> some View {
        ContentUnavailableView {
            Label("Every App Is Up to Date", systemImage: "checkmark.seal")
        } description: {
            Text("TidyPaws checked \(Words.count(updates.looked, "app")) \(Words.ago(updates.checkedAt).lowercased()).")
        } actions: {
            Button("Check Again") { model.checkAppUpdates() }
        }
        .frame(maxHeight: .infinity)
    }

    private func list(_ updates: AppUpdates) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(updates.candidates) { candidate in
                    UpdateRow(model: model, candidate: candidate, outcome: model.updateOutcomes[candidate.appPath])
                    Divider().padding(.leading, 76)
                }
                if !updates.appStoreApps.isEmpty { AppStoreRow(updates: updates) }
                if !updates.problems.isEmpty { ProblemsRow(problems: updates.problems) }
            }
            .padding(.vertical, 6)
        }
    }

    private func bar(_ updates: AppUpdates) -> some View {
        let installable = updates.installable
        return HStack(spacing: 12) {
            Image(systemName: Tool.updater.symbol).foregroundStyle(Theme.accentText)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Words.count(installable.count, "update")) TidyPaws can install").font(.headline)
                Text(installable.contains(where: \.installsPackage)
                     ? "Each app quits while its new version goes in, or Installer opens for those with their own installer."
                     : "Each app quits while its new version goes in.")
                    .font(.callout).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            PawButton(installable.count == 1 ? "Update" : "Update All", symbol: "arrow.down.circle.fill", look: .teal) {
                model.confirmUpdatingAll()
            }
            .fixedSize()
            .disabled(model.snapshot?.work != nil)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

/// While the Updater checks or installs, across the top of the panel.
private struct UpdaterProgress: View {
    let model: AppModel
    let work: WorkProgress

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            if work.kind == .scanning {
                Text(work.current.isEmpty ? "Checking for updates…" : "Checking \(UpdateWords.name(work.current))…")
                    .lineLimit(1)
                Spacer()
                if work.bytes > 0 {
                    Text("\(Words.count(Int(work.bytes), "feed")) read").monospacedDigit().foregroundStyle(Theme.textSecondary)
                }
            } else {
                Text(work.current.isEmpty ? "Updating…" : work.current + "…").lineLimit(1)
                Spacer()
            }
            Button(work.stopping ? "Stopping…" : "Stop") { model.stop() }
                .disabled(work.stopping)
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Theme.accent.opacity(0.08))
    }
}

/// One app with a newer version: from where, what's new, and how it's updated.
private struct UpdateRow: View {
    let model: AppModel
    let candidate: UpdateCandidate
    let outcome: UpdateOutcome?
    @State private var showsNotes = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(nsImage: FileIcons.icon(candidate.appPath))
                .resizable()
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(candidate.appName).font(.headline)
                    Text("\(candidate.installedVersion) → \(candidate.availableVersion ?? "newer")")
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
                Text(UpdateWords.source(candidate)).font(.callout).foregroundStyle(Theme.textSecondary)
                if let summary = candidate.summary {
                    Text(summary).font(.callout).foregroundStyle(Theme.textSecondary).lineLimit(2)
                }
                notes
                if let problem = outcome?.problem {
                    Text(problem).font(.callout).foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            action
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var notes: some View {
        switch candidate.releaseNotes {
        case let .link(url):
            Link("What’s New", destination: url).font(.callout).foregroundStyle(Theme.accentText)
        case let .text(text, format):
            let plain = UpdateWords.plain(text, format: format)
            if !plain.isEmpty {
                Button(showsNotes ? "Hide What’s New" : "What’s New") { showsNotes.toggle() }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(Theme.accentText)
                if showsNotes {
                    Text(plain)
                        .font(.callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: 560, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.textPrimary.opacity(0.05)))
                }
            }
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private var action: some View {
        let busy = model.snapshot?.work != nil
        if let problem = InstallPlan.problem(for: candidate) {
            VStack(alignment: .trailing, spacing: 4) {
                Button("Open App") { NSWorkspace.shared.open(URL(fileURLWithPath: candidate.appPath)) }
                Text(problem.description)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 220, alignment: .trailing)
            }
        } else if candidate.source == .updatesItself {
            VStack(alignment: .trailing, spacing: 4) {
                Button("Open App") { NSWorkspace.shared.open(URL(fileURLWithPath: candidate.appPath)) }
                Text("It updates itself once it’s open.").font(.caption).foregroundStyle(Theme.textSecondary)
            }
        } else if candidate.source == .appStore {
            VStack(alignment: .trailing, spacing: 4) {
                Button("Update in App Store") { NSWorkspace.shared.open(candidate.appStorePage) }
                    .help("Opens \(candidate.appName)’s page in the App Store, where its Update button is")
                Text("The App Store installs it.").font(.caption).foregroundStyle(Theme.textSecondary)
            }
        } else {
            Button(outcome?.problem == nil ? "Update" : "Try Again") { model.install([candidate]) }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(busy)
                .help(candidate.installsPackage
                      ? "Downloads it, checks it’s from \(candidate.appName)’s developer, then opens its installer"
                      : "Downloads it, checks it’s from \(candidate.appName)’s developer, then quits \(candidate.appName) and puts the new version in")
        }
    }
}

/// The App Store's apps: it updates them. Those Apple said have a newer version are listed above; this says what
/// Apple's answer didn't cover, or that Apple wasn't asked.
private struct AppStoreRow: View {
    let updates: AppUpdates

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "bag")
                .font(.title2)
                .foregroundStyle(Theme.accentText)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(Words.count(updates.appStoreApps.count, "app")) from the App Store").font(.headline)
                Text(Self.words(updates))
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Open App Store Updates") {
                if let url = URL(string: "macappstore://showUpdatesPage") { NSWorkspace.shared.open(url) }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

extension AppStoreRow {
    /// What Apple said about the App Store's apps, or that it wasn't asked.
    static func words(_ updates: AppUpdates) -> String {
        guard let answer = updates.appStore else {
            return "The App Store updates them itself. To see which have updates here, turn on “Ask Apple which App Store apps have updates” in Settings ▸ General."
        }
        if answer.problem != nil { return "The App Store updates them itself, and its Updates page shows which have updates." }
        let newer = updates.candidates.filter { $0.source == .appStore }.count
        let found = newer == 0 ? "Apple says none has an update."
            : newer == 1 ? "Apple says one has an update, listed above." : "Apple says \(newer) have updates, listed above."
        guard !answer.unanswered.isEmpty else { return found + " The App Store installs them." }
        let names = Words.list(answer.unanswered.map(UpdateWords.name))
        return found + " Apple’s answer didn’t cover \(names), sold for iPhone and iPad too or not in this country’s store: the App Store’s Updates page shows theirs."
    }
}

/// Apps whose own update feed couldn't be read.
private struct ProblemsRow: View {
    let problems: [AppUpdates.Problem]
    @State private var opens = false

    var body: some View {
        DisclosureGroup(isExpanded: $opens) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(problems, id: \.appPath) { problem in
                    Text("\(problem.appName): \(problem.reason)").font(.callout).foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.top, 4)
        } label: {
            Text("TidyPaws couldn’t check \(Words.count(problems.count, "app")) for updates")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

/// Asks before installing several updates, saying what happens to each app.
struct ConfirmUpdatesSheet: View {
    let model: AppModel
    let batch: AppModel.UpdateBatch
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(batch.candidates.count == 1 ? "Update \(batch.candidates[0].appName)?" : "Update \(batch.candidates.count) apps?")
                .font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(batch.candidates) { candidate in
                    HStack(spacing: 8) {
                        Image(nsImage: FileIcons.icon(candidate.appPath)).resizable().frame(width: 20, height: 20)
                        Text(candidate.appName)
                        Spacer()
                        Text("\(candidate.installedVersion) → \(candidate.availableVersion ?? "newer")")
                            .monospacedDigit()
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            Text("Each download is checked against what its developer published, and each new copy must be signed by the same developer, before anything is opened. Each app quits while its new version goes in; the old copies go to the Trash.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(batch.candidates.count == 1 ? "Update" : "Update All") { model.install(batch.candidates) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 440)
    }
}

enum UpdateWords {
    static func name(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    /// Where an update comes from, and who installs it.
    static func source(_ candidate: UpdateCandidate) -> String {
        switch candidate.source {
        case .sparkle: "From its developer"
        case .cask: candidate.isHomebrewInstalled ? "Homebrew installed it, so Homebrew updates it" : "From its developer, as Homebrew lists it"
        case .updatesItself: "From its developer"
        case .appStore: "From the App Store"
        }
    }

    /// Release notes as plain text: HTML without its tags, Markdown as written.
    static func plain(_ text: String, format: ReleaseNotes.TextFormat) -> String {
        guard format == .html else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var plain = text
        for (pattern, with) in [("(?i)<br\\s*/?>", "\n"), ("(?i)</(p|div|h[1-6]|li|ul|ol)>", "\n"), ("(?i)<li[^>]*>", "• "),
                                ("<[^>]+>", "")] {
            plain = plain.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        for (entity, character) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "’"), ("&nbsp;", " ")] {
            plain = plain.replacingOccurrences(of: entity, with: character)
        }
        return plain.replacingOccurrences(of: "\n[ \t]*\n+", with: "\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
