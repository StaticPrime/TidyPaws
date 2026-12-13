import TidyPawsKit
import SwiftUI

/// Said across the top when there's a newer version of TidyPaws: found by TidyPaws Helper, or by the check as TidyPaws
/// opened.
struct UpdateBanner: View {
    let model: AppModel

    var body: some View {
        if let version = model.snapshot?.updateAvailable ?? model.updater.found {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.onBackdrop).font(.body.weight(.semibold))
                Text("TidyPaws \(version) is available.").foregroundStyle(Theme.onBackdrop)
                Spacer()
                Button("Update…") { model.updater.install() }.buttonStyle(PillButtonStyle(prominent: true))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .backdropCard(radius: 14)
            .padding(.horizontal, 24)
            .padding(.top, 10)
        }
    }
}

/// How an update is getting on.
struct UpdateSheet: View {
    let updater: AppUpdater

    var body: some View {
        VStack(spacing: 14) {
            Pug(size: 90)
            switch updater.stage {
            case .idle:
                EmptyView()
            case .checking:
                Text("Checking for updates…").font(.headline)
                ProgressView()
                Button("Cancel") { updater.cancel() }
            case let .downloading(version, received, size):
                Text("Downloading TidyPaws \(version)").font(.headline)
                ProgressView(value: Double(received), total: Double(max(size, 1)))
                Text("\(received.formatted(.byteCount(style: .file))) of \(size.formatted(.byteCount(style: .file)))")
                    .font(.caption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                Button("Cancel") { updater.cancel() }
            case let .installing(version, fraction, phase, started):
                Text("Installing TidyPaws \(version)").font(.headline)
                if started {
                    ProgressView(value: fraction)
                    Text(phase).font(.caption).foregroundStyle(Theme.textSecondary)
                } else {
                    ProgressView()
                    Text("Waiting for an administrator’s password…").font(.caption).foregroundStyle(Theme.textSecondary)
                }
            case .restarting:
                Text("Opening the new version…").font(.headline)
                ProgressView()
            case let .notice(title, detail):
                Text(title).font(.headline).multilineTextAlignment(.center)
                Text(detail).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("OK") { updater.dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 360)
        .interactiveDismissDisabled()
    }
}
