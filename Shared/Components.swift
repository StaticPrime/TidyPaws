import AppKit
import SwiftUI
import TidyPawsKit

enum Words {
    /// "Just now", "5 minutes ago", "yesterday"…
    static func ago(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "Never" }
        if now.timeIntervalSince(date) < 60 { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now).capitalizedFirst
    }

    static func count(_ number: Int, _ noun: String) -> String {
        "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")"
    }

    /// "1.2 GB", as Finder writes sizes.
    static func size(_ bytes: Int64) -> String { Sizes.text(bytes) }

    /// A path with the home folder shortened.
    static func path(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    /// "A", "A and B", "A, B and C".
    static func list(_ words: [String]) -> String {
        guard let last = words.last else { return "" }
        return words.count == 1 ? last : words.dropLast().joined(separator: ", ") + " and " + last
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// A panel that things sit on.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .glassPanel()
    }
}

/// The TidyPaws pug, with its broom.
struct Pug: View {
    var size: CGFloat

    var body: some View {
        Image("Pug")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension Words {
    /// What the button that removes what's ticked says: Clutter's tools only ever move things to the Trash.
    static func cleaning(_ tools: [Tool], _ bytes: Int64) -> String {
        // Privacy's traces are cleared, whatever space they take.
        if !tools.isEmpty, tools.allSatisfy({ $0 == .privacy }) { return "Clear" }
        let verb = !tools.isEmpty && tools.allSatisfy(Tool.clutter.contains) ? "Move to Trash" : "Clean"
        return bytes == 0 ? verb : "\(verb) \(size(bytes))"
    }
}
