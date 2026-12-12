import SwiftUI
import TidyPawsKit

/// Cloud Folders: how much of iCloud Drive and each other cloud folder is kept on this Mac, and its largest
/// downloaded files, whose downloads can be removed so they're only in the cloud.
struct CloudFoldersView: View {
    let model: AppModel
    /// The Mac's own light or dark, for the files' panel.
    let colorScheme: ColorScheme

    var body: some View {
        Group {
            if model.snapshot == nil {
                WakingScene()
            } else if let work = model.snapshot?.work, work.tools.contains(.cloudFolders) {
                WorkingScene(model: model, page: .cloudFolders, work: work)
            } else if let reports = model.cloud {
                if reports.isEmpty {
                    NoCloudScene(model: model)
                } else {
                    CloudScene(model: model, reports: reports, colorScheme: colorScheme)
                }
            } else {
                CloudLanding(model: model)
            }
        }
        .transition(.opacity)
    }
}

/// What Cloud Folders does, before it's measured anything.
private struct CloudLanding: View {
    let model: AppModel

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
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Cloud Folders")
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.onBackdrop)
                    .accessibilityAddTraits(.isHeader)
                Text(AppModel.Page.cloudFolders.purpose)
                    .font(.title3)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            point("icloud.and.arrow.down", .blue, "Only what’s on this Mac",
                  "TidyPaws measures the folders iCloud Drive, Dropbox, Google Drive, OneDrive and others keep here. It never signs in anywhere, and nothing is downloaded.")
            point("arrow.down.to.line.compact", .teal, "Remove a download, keep the file",
                  "A file whose download is removed stays in the cloud and on your other devices, and comes back when you open it. What you set to Keep Downloaded stays.")
            PawButton("Measure") { model.measureCloud() }
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel("Measure your cloud folders")
                .padding(.top, 4)
        }
        .frame(maxWidth: 440, alignment: .leading)
    }

    private func point(_ symbol: String, _ palette: TilePalette, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            IconTile(symbol: symbol, palette: palette, size: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Theme.onBackdrop)
                Text(text)
                    .font(.callout)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// When there are no cloud folders on this Mac.
private struct NoCloudScene: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            PugDisc(size: 220).padding(.bottom, 12)
            Text("No cloud folders here")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.onBackdrop)
            Text("iCloud Drive isn’t on, and no other cloud service keeps a folder on this Mac.")
                .font(.title3)
                .foregroundStyle(Theme.onBackdropSecondary)
                .multilineTextAlignment(.center)
            Button("Measure Again") { model.measureCloud() }
                .buttonStyle(PillButtonStyle())
                .padding(.top, 10)
        }
        .padding(36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) { SceneTitle("Cloud Folders") }
    }
}

/// Every cloud folder down the left, and the open one's largest downloaded files on the right.
private struct CloudScene: View {
    let model: AppModel
    let reports: [CloudFolderReport]
    let colorScheme: ColorScheme

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Spacer()
                Button { model.measureCloud() } label: {
                    Label("Measure Again", systemImage: "arrow.clockwise")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.onBackdrop)
                }
                .buttonStyle(.plain)
            }
            if let report = model.snapshot?.cleaned, report.tools.contains(.cloudFolders) {
                BackdropNote(symbol: report.skipped.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                             text: Self.said(report)) {
                    Button("OK") { model.perform(.dismiss([.cloudFolders])) }.buttonStyle(PillButtonStyle())
                }
            }
            GeometryReader { proxy in
            HStack(alignment: .top, spacing: 14) {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(reports) { report in
                            ProviderCard(report: report, selected: report.id == model.openCloudFolder?.id)
                                .onTapGesture { model.cloudFolder = report.id }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { model.cloudFolder = report.id }
                        }
                    }
                }
                .scrollIndicators(.automatic)
                // A third of the width, so the files beside them keep room in a small window.
                .frame(width: min(300, max(230, proxy.size.width / 3)))
                if let open = model.openCloudFolder {
                    CloudFiles(model: model, report: open)
                        .environment(\.colorScheme, colorScheme)
                }
            }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 16)
        .overlay(alignment: .top) { SceneTitle("Cloud Folders") }
    }

    static func said(_ report: CleanReport) -> String {
        var words: String
        if report.trashedItems > 0 {
            words = "\(Words.count(report.trashedItems, "file")), \(Words.size(report.trashedBytes)), went to the Trash."
        } else if report.freed > 0 {
            words = "Removed downloads freed \(Words.size(report.freed)). The files are still in the cloud."
        } else {
            words = "Nothing was removed."
        }
        if let skip = report.skipped.first {
            words += report.skipped.count == 1 ? " \((skip.path as NSString).lastPathComponent) was left: \(skip.reason)"
                : " \(report.skipped.count) were left, such as \((skip.path as NSString).lastPathComponent): \(skip.reason)"
        }
        return words
    }
}

/// One cloud folder: on this Mac against only in the cloud.
private struct ProviderCard: View {
    let report: CloudFolderReport
    let selected: Bool

    var body: some View {
        let provider = report.provider
        let total = max(report.onThisMac + report.inCloud, 1)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                IconTile(symbol: provider.service == .iCloudDrive ? "icloud.fill" : "cloud.fill",
                         palette: provider.service == .iCloudDrive ? .blue : .violet, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(provider.name).font(.headline).foregroundStyle(Theme.onBackdrop).lineLimit(1)
                    if !provider.syncs {
                        Text("No longer syncing").font(.caption).foregroundStyle(Theme.onBackdropSecondary).lineLimit(1)
                    } else if let account = provider.account {
                        Text(account).font(.caption).foregroundStyle(Theme.onBackdropSecondary).lineLimit(1)
                    }
                }
            }
            Text("\(Words.size(report.onThisMac)) on this Mac")
                .font(.system(.title3, design: .rounded).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Theme.onBackdrop)
            GeometryReader { proxy in
                Capsule().fill(.white.opacity(0.16))
                    .overlay(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.8))
                            .frame(width: proxy.size.width * CGFloat(report.onThisMac) / CGFloat(total))
                    }
            }
            .frame(height: 6)
            Text(provider.syncs ? "\(Words.size(report.inCloud)) only in the cloud · \(Words.count(report.items, "file"))"
                 : Words.count(report.items, "file"))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(Theme.onBackdropSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .backdropCard(radius: 16)
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 2)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The open cloud folder's largest files kept on this Mac, to tick, and what to do with them.
private struct CloudFiles: View {
    let model: AppModel
    let report: CloudFolderReport

    var body: some View {
        let provider = report.provider
        let chosen = model.cloudChosenFiles
        let bytes = chosen.reduce(0) { $0 + $1.bytes }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Largest Files on This Mac").font(.title3.weight(.semibold))
                Text(provider.syncs ? "Files of 100 MB or more that \(provider.displayName) keeps downloaded here."
                     : "Files of 100 MB or more in this folder.")
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            if let since = provider.keptSince {
                PanelNote(symbol: "info.circle",
                          text: "macOS kept this folder when \(provider.name) was signed out or reset (\(since)). It no longer syncs, so what’s in it is only on this Mac: moving a file to the Trash frees its space here, and nothing in the cloud changes.",
                          color: Theme.textSecondary)
            } else if !provider.removesDownloads {
                PanelNote(symbol: "info.circle",
                          text: "TidyPaws can’t remove \(provider.name)’s downloads itself. Show a file in Finder, Control-click it and choose Remove Download.")
            }
            if !report.unreadable.isEmpty {
                PanelNote(symbol: "lock", text: "TidyPaws couldn’t look inside \(Words.count(report.unreadable.count, "folder")) here.")
            }
            Divider()
            if report.largeFiles.isEmpty {
                ContentUnavailableView("No Large Files", systemImage: "icloud",
                                       description: Text(provider.syncs ? "Nothing of 100 MB or more from \(provider.name) is kept on this Mac."
                                                         : "Nothing in this folder is 100 MB or more."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(report.largeFiles) { file in
                            CloudRow(model: model, provider: provider, file: file)
                            Divider().padding(.leading, 76)
                        }
                    }
                }
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                bar(compact: false)
                bar(compact: true)
            }
            .padding(.horizontal, 18)
            .frame(height: 64)
            .background(Theme.canvas)
        }
        .foregroundStyle(Theme.textPrimary)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
    }

    /// What's ticked and what can be done with it. In a small window the count sits over the size, and Move to Trash
    /// is its symbol.
    private func bar(compact: Bool) -> some View {
        let provider = report.provider
        let chosen = model.cloudChosenFiles
        let bytes = chosen.reduce(0) { $0 + $1.bytes }
        return HStack(spacing: 12) {
            let count = Text(chosen.isEmpty ? "Nothing ticked" : "\(Words.count(chosen.count, "file")) ticked")
                .font(.headline)
            let size = Text(Words.size(bytes)).font(.system(.headline, design: .rounded)).monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
            if compact {
                VStack(alignment: .leading, spacing: 1) {
                    count
                    if !chosen.isEmpty { size }
                }
            } else {
                count
                if !chosen.isEmpty { size }
            }
            Spacer(minLength: 8)
            let trashHelp = provider.syncs ? "Deletes them from \(provider.name), on every device" : "Frees their space on this Mac"
            Group {
                if compact {
                    Button { model.confirmingCloud = .moveToTrash } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Move to Trash…")
                        .help("Move to Trash… " + trashHelp)
                } else {
                    Button("Move to Trash…") { model.confirmingCloud = .moveToTrash }
                        .help(trashHelp)
                }
            }
            .controlSize(.large)
            .disabled(chosen.isEmpty)
            PawButton("Remove Downloads", look: .teal) {
                model.confirmingCloud = .removeDownloads
            }
            .disabled(chosen.isEmpty || !provider.removesDownloads)
        }
    }
}

private struct CloudRow: View {
    let model: AppModel
    let provider: CloudProvider
    let file: CloudFile

    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { model.cloudChosen.contains(file.path) }, set: { _ in model.toggle(file) })) {
                Text(file.name)
            }
            .toggleStyle(TickBoxStyle())
            .disabled(file.isPinned)
            .opacity(file.isPinned ? 0.35 : 1)
            Image(nsImage: FileIcons.icon(file.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if file.isPinned {
                    Label("Kept downloaded", systemImage: "pin.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    Text(provider.place(of: file.path))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            Spacer(minLength: 8)
            if let modified = file.modified {
                Text(modified, format: .dateTime.day().month(.abbreviated).year())
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
            Text(Words.size(file.bytes))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 72, alignment: .trailing)
            Button { model.reveal(file.path) } label: {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
            }
            .buttonStyle(.plain)
            .help("Show in Finder")
            .accessibilityLabel("Show \(file.name) in Finder")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(file) }
        .contextMenu {
            Button("Show in Finder") { model.reveal(file.path) }
        }
    }
}

/// Asks before removing downloads, or moving cloud files to the Trash.
struct ConfirmCloudSheet: View {
    let model: AppModel
    let action: CloudAction
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let files = model.cloudChosenFiles
        let bytes = files.reduce(0) { $0 + $1.bytes }
        let provider = model.openCloudFolder?.provider
        let name = provider?.name ?? "the cloud"
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Pug(size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(action == .removeDownloads ? "Remove \(Words.size(bytes)) of downloads?"
                         : "Move \(Words.count(files.count, "file")) to the Trash?").font(.title2.bold())
                    Text(files.count <= 3 ? "\(Words.list(files.map(\.name))), from \(name)." : "\(Words.count(files.count, "file")) from \(name).").foregroundStyle(Theme.textSecondary)
                }
            }
            if action == .removeDownloads {
                Label("They stay in \(name) and on your other devices, and download again when you open them here.",
                      systemImage: "icloud.and.arrow.down")
                    .fixedSize(horizontal: false, vertical: true)
                Label("The space is free straight away. Anything set to Keep Downloaded is left.", systemImage: "internaldrive")
                    .fixedSize(horizontal: false, vertical: true)
            } else if provider?.syncs == false {
                Label("This folder no longer syncs, so they’re only on this Mac. Nothing in \(name) changes.", systemImage: "info.circle")
                    .fixedSize(horizontal: false, vertical: true)
                Label("Their space is free once the Trash is emptied. Until then, Activity can put them back.", systemImage: "trash")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label("Moving them to the Trash deletes them from \(name), on every device that uses it, once the Trash is emptied.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.caution)
                    .fixedSize(horizontal: false, vertical: true)
                Label("Until then, Activity can put them back. To keep them in the cloud, remove their downloads instead.",
                      systemImage: "trash")
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action == .removeDownloads ? "Remove Downloads" : "Move to Trash") { model.perform(action) }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .labelStyle(SheetLineStyle())
        .padding(24)
        .frame(width: 480)
    }
}
