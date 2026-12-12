import SwiftUI
import TidyPawsKit

/// What Privacy's landing page says in place of its one tool: what it clears, and what it never touches.
struct PrivacyLanding: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            line("globe", .violet, "Browsers",
                 "History, cookies, caches and site data of Safari, Chrome, Firefox and other browsers, profile by profile.")
            line("laptopcomputer", .teal, "macOS",
                 "Recent items, Finder’s recent folders, Quick Look’s thumbnails and the list of what you’ve downloaded.")
            line("lock.fill", .amber, "Never touched",
                 "Passwords, autofill, bookmarks, extensions and open tabs, in every browser.")
        }
    }

    private func line(_ symbol: String, _ palette: TilePalette, _ title: String, _ text: String) -> some View {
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
        .accessibilityElement(children: .combine)
    }
}

extension ResultItem {
    /// The kind of trace one of Privacy's items is.
    var privacyCategory: PrivacyCategory? { PrivacyCategory(item: id) }
}
