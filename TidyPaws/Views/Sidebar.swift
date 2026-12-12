import SwiftUI
import TidyPawsKit

/// The sections down the window's left side, on a panel of their own with TidyPaws' name at the top. Each says how
/// much its last scan found, until that's dealt with.
struct Sidebar: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // As big as a section's own title.
            Text("TidyPaws")
                .font(.system(size: 46, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.onBackdrop)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.bottom, 16)
                .accessibilityAddTraits(.isHeader)
            item(.tidyUp)
            item(.cleanup)
            item(.speed)
            item(.applications)
            item(.clutter)
            item(.spaceMap)
            item(.cloudFolders)
            item(.privacy)
            Spacer()
            item(.tools)
            item(.activity)
        }
        .padding(.top, 14)
        .padding(.bottom, 12)
        .padding(.horizontal, 10)
        .frame(width: 244, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            shape.fill(.black.opacity(0.2))
            shape.strokeBorder(.white.opacity(0.1))
        }
        // Below the window's own buttons, which stay clear of the panel.
        .padding(8)
    }

    private func item(_ page: AppModel.Page) -> some View {
        let selected = model.page == page
        let found = waiting(page)
        // Updates the last check found, on Applications, when nothing else there is waiting.
        let updates = found == nil && page == .applications ? model.snapshot?.appUpdateCount ?? 0 : 0
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { model.go(page) } label: {
            HStack(spacing: 11) {
                SectionIcon(symbol: page.symbol, selected: selected)
                Text(page.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.onBackdrop)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let found {
                    Text(Words.size(found))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(Theme.onBackdrop)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.white.opacity(0.16)))
                } else if updates > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down")
                        Text(updates.formatted())
                    }
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .fixedSize()
                    .foregroundStyle(Theme.onBackdrop)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.white.opacity(0.16)))
                }
            }
            .padding(7)
            .background {
                if selected {
                    shape.fill(.white.opacity(0.14))
                    shape.strokeBorder(.white.opacity(0.14))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(found.map { "\(page.title), \(Words.size($0)) found" }
            ?? (updates > 0 ? "\(page.title), \(Words.count(updates, "update")) waiting" : page.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// How much a section's scan found that hasn't been dealt with yet; nil when there's nothing waiting.
    private func waiting(_ page: AppModel.Page) -> Int64? {
        // What Tidy Up found is Cleanup's and Clutter's, which say so themselves.
        guard page != .tidyUp else { return nil }
        let bytes = model.foundBytes(page.tools)
        return bytes > 0 ? bytes : nil
    }
}
