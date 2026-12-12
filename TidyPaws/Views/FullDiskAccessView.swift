import AppKit
import SwiftUI

/// How to give TidyPaws Full Disk Access, which only the person using the Mac can do.
struct FullDiskAccessView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Pug(size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Let TidyPaws look everywhere").font(.title2.bold())
                    Text("macOS keeps some apps’ files, browsers and more from other apps until you say otherwise, so TidyPaws can’t see the clutter there.")
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            step(1, "Open Full Disk Access in System Settings.")
            step(2, "Switch on TidyPaws. If it isn’t listed, drag it into the list from your Applications folder.")
            step(3, "Come back here. This window closes by itself once TidyPaws can look.")
            Text("TidyPaws looks at your files on your Mac only. Nothing about them is sent anywhere.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
            HStack {
                Button("Not Now") {
                    model.stopAwaitingFullDiskAccess()
                    dismiss()
                }
                Spacer()
                Button("Show TidyPaws in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                Button("Open System Settings") { model.openFullDiskAccessSettings() }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .tint(Theme.accent)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.bold())
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.accent.opacity(0.15)))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
