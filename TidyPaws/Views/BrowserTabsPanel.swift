import PuggleLink
import SwiftUI
import TidyPawsKit

/// Speed's Browser Tabs: each browser that's open, what it uses with its helpers, and the pages open in it more than
/// once, whose extra copies can be closed. Nothing is asked of a browser until Look at Tabs is clicked.
struct BrowserTabsPanel: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                PanelHeading(title: "Browser Tabs",
                             text: "Pages open in more than one tab, in each browser that’s open. Closing the extra copies leaves each page open once, and gives back what they use.")
                if model.browserTabs != nil {
                    Button { model.lookAtTabs() } label: {
                        Label("Look at Tabs Again", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }
                    .help("Look at Tabs Again")
                    .disabled(model.lookingAtTabs)
                        .padding(.trailing, 18)
                        .padding(.top, 14)
                }
            }
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            let chosen = model.chosenTabs.count
            PanelBar(text: chosen == 0 ? "Nothing ticked" : "\(Words.count(chosen, "tab")) ticked") {
                Button("Close Tabs…") { model.confirmingSpeed = .closeTabs }
                    .disabled(chosen == 0 || model.lookingAtTabs)
            }
        }
    }

    /// Extensions are HealthyPaws' to look over, so the panel points there.
    private var hasHealthyPaws: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: PuggleLink.healthyPawsApp) != nil
    }

    @ViewBuilder private var content: some View {
        if let looks = model.browserTabs {
            if looks.isEmpty {
                ContentUnavailableView("No Browser Open", systemImage: "safari",
                                       description: Text("Open Safari, Chrome, Brave, Edge or Vivaldi, then look again."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(looks) { look in BrowserSection(model: model, look: look) }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Firefox and Arc can’t be asked for their tabs. TidyPaws can’t tell which tabs are pinned, so in Safari, whose pinned tabs show in every window, only tabs in the same window are compared.")
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("HealthyPaws, our free antivirus, looks over your browsers’ extensions.")
                                Button(hasHealthyPaws ? "Open HealthyPaws" : "Learn More") { model.openHealthyPaws() }
                                    .buttonStyle(.link)
                                    .foregroundStyle(Theme.accentText)
                            }
                        }
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(18)
                    }
                }
            }
        } else if model.lookingAtTabs {
            ProgressView("Asking your browsers…")
        } else {
            VStack(spacing: 14) {
                Image(systemName: "rectangle.stack")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.accentText)
                    .accessibilityHidden(true)
                Text("TidyPaws asks each browser that’s open for its tabs. The first time, macOS asks whether TidyPaws may. Only each tab’s address and title are read, never what’s on the page.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 400)
                Button("Look at Tabs") { model.lookAtTabs() }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                Text("A browser that isn’t open is never asked, so it isn’t started.")
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(24)
        }
    }
}

/// One browser: its tabs and what it uses, then its pages open more than once.
private struct BrowserSection: View {
    let model: AppModel
    let look: BrowserTabsLook

    private var summary: String {
        guard look.problem == nil else { return "Couldn’t be asked" }
        let twice = look.duplicates.count
        return Words.count(look.tabs.count, "tab") + (twice == 0 ? "" : " · \(Words.count(twice, "page")) open more than once")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: FileManager.default.fileExists(atPath: look.path) ? FileIcons.icon(look.path)
                      : NSWorkspace.shared.icon(for: .application))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(look.browser.name).font(.headline)
                    Text(summary).font(.caption).foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 8)
                if let memory = look.memory {
                    Text("\(Words.size(Int64(memory))) of memory")
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                        .help("What \(look.browser.name) and its helpers use together")
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 8)
            Group {
                switch look.problem {
                case .notAllowed:
                    HStack(alignment: .top, spacing: 10) {
                        Label("macOS didn’t let TidyPaws ask \(look.browser.name). Allow it in System Settings ▸ Privacy & Security ▸ Automation.",
                              systemImage: "lock.fill")
                            .foregroundStyle(Theme.caution)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Open Settings") { NSWorkspace.shared.open(AppModel.automationSettings) }
                    }
                case let .failed(reason):
                    Label(reason, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.caution)
                        .fixedSize(horizontal: false, vertical: true)
                case nil:
                    if look.duplicates.isEmpty {
                        Text("No page is open more than once.").foregroundStyle(Theme.textSecondary)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(look.duplicates) { duplicates in
                                DuplicateRow(model: model, duplicates: duplicates)
                                if duplicates.id != look.duplicates.last?.id { Divider().padding(.leading, 34) }
                            }
                        }
                    }
                }
            }
            .font(.callout)
            .padding(.leading, 62)
            .padding(.trailing, 18)
            .padding(.bottom, 14)
            Divider()
        }
    }
}

/// A page open more than once: ticked, its extra copies close.
private struct DuplicateRow: View {
    let model: AppModel
    let duplicates: DuplicateTabs

    var body: some View {
        let extra = duplicates.extra
        let ticked = extra.filter { model.tabsChosen.contains($0.id) }.count
        let kept = duplicates.kept
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { ticked == extra.count }, set: { model.choose(duplicates, $0) })) {
                Text("Close the extra copies of \(kept?.title ?? duplicates.page)")
            }
            .toggleStyle(TickBoxStyle(mixed: ticked > 0 && ticked < extra.count))
            VStack(alignment: .leading, spacing: 2) {
                Text(kept.map { $0.title.isEmpty ? duplicates.page : $0.title } ?? duplicates.page)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(duplicates.page)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text("\(duplicates.tabs.count) tabs")
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .help("Open in \(duplicates.tabs.count) tabs. Closing the extra copies leaves it open in one.")
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { model.choose(duplicates, ticked < extra.count) }
    }
}
