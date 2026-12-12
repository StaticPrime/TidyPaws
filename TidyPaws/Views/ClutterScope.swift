import SwiftUI
import TidyPawsKit

/// Where Clutter looks, on its landing page: the home folder unless the person picks another folder or a drive.
/// Downloads always looks in the Downloads folder.
struct ClutterScope: View {
    let model: AppModel

    private var folder: String { model.settings.clutterFolder ?? NSHomeDirectory() }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            IconTile(symbol: "folder.fill", palette: .violet, size: 30)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("Look in").font(.headline).foregroundStyle(Theme.onBackdrop)
                    Menu {
                        Button("Home Folder") { model.lookForClutter(in: nil) }
                        let drives = SpaceTarget.all().filter(\.isVolume)
                        if !drives.isEmpty {
                            Divider()
                            ForEach(drives) { drive in
                                Button(drive.name) { model.lookForClutter(in: drive.path) }
                            }
                        }
                        Divider()
                        Button("Choose a Folder…") { model.chooseClutterFolder() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(nsImage: FileIcons.icon(folder))
                                .resizable()
                                .frame(width: 18, height: 18)
                                .accessibilityHidden(true)
                            Text(Self.name(folder))
                                .font(.headline)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(Theme.onBackdrop)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.14)))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Look in \(Self.name(folder))")
                }
                Text("Large & Old Files, Duplicates and Similar Images look here. Downloads looks in your Downloads folder.")
                    .font(.callout)
                    .foregroundStyle(Theme.onBackdropSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The folder as the menu names it: the home folder is "Home Folder", as it is in the menu.
    static func name(_ folder: String) -> String {
        folder == NSHomeDirectory() ? "Home Folder" : FileManager.default.displayName(atPath: folder)
    }
}
