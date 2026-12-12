import AppKit
import SwiftUI
import TidyPawsKit

/// How the panel writes its figures.
nonisolated enum PanelText {
    /// "1.2 GB", as Finder writes sizes on a disk.
    static func bytes(_ count: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: max(count, 0))
    }

    /// "16 GB", as Activity Monitor writes memory.
    static func memory(_ count: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(clamping: count))
    }

    /// "1.2 MB/s"; a dash until there are two readings to tell it from.
    static func rate(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond, bytesPerSecond.isFinite, bytesPerSecond >= 0 else { return "–" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(bytesPerSecond)) + "/s"
    }

    /// "23%" of a share from 0 to 1; a dash when it isn't known yet.
    static func percent(_ share: Double?) -> String {
        guard let share, share.isFinite else { return "–" }
        let percent = share * 100
        return percent > 0 && percent < 1 ? "<1%" : "\(Int(percent.rounded()))%"
    }

    /// "3 days, 4 hours".
    static func duration(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = seconds >= 3600 ? [.day, .hour] : [.minute]
        return formatter.string(from: max(seconds, 60)) ?? ""
    }

    /// "2 hr, 15 min".
    static func minutes(_ minutes: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = [.hour, .minute]
        return formatter.string(from: TimeInterval(max(minutes, 1) * 60)) ?? ""
    }
}

/// The panel's fonts: the system's, a size smaller than a window's, as a menu's are.
extension Font {
    static func panel(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

/// One section of the panel, on a card a shade off the panel's glass.
struct PanelCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: 8) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(shape.fill(Theme.paneCard))
            .overlay(shape.strokeBorder(Theme.divider.opacity(0.8), lineWidth: 0.5))
    }
}

/// A section's title: its symbol and name, and its headline figure on the right.
struct PanelSectionTitle: View {
    let symbol: String
    let title: String
    var value: String?
    var valueColor = Theme.textPrimary
    var symbolColor = Theme.accent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.panel(11.5, .semibold))
                .foregroundStyle(symbolColor)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(title)
                .font(.panel(12.5, .semibold))
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 6)
            if let value {
                Text(value)
                    .font(.panel(12.5, .semibold).monospacedDigit())
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
            }
        }
    }
}

/// Words under a figure, in the quieter colour.
struct PanelNote: View {
    let text: String
    var color = Theme.textSecondary

    init(_ text: String, color: Color = Theme.textSecondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.panel(11))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A bar in parts, as Finder's storage bar and Activity Monitor's memory are drawn: each part's share of the whole,
/// left to right, on the empty track.
struct SegmentBar: View {
    struct Part {
        var value: Double
        var color: Color
    }

    let parts: [Part]
    let whole: Double
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    Rectangle()
                        .fill(part.color)
                        .frame(width: width(of: part, in: geometry.size.width))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.track)
            .clipShape(Capsule())
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private func width(of part: Part, in total: CGFloat) -> CGFloat {
        guard whole > 0, part.value.isFinite, part.value > 0 else { return 0 }
        return total * CGFloat(min(part.value / whole, 1))
    }
}

/// What a bar's colours stand for: a dot of each, its name and its figure, wrapping onto another line when they don't
/// fit on one.
struct Legend: View {
    struct Entry: Identifiable {
        var color: Color
        var text: String
        var id: String { text }
    }

    let entries: [Entry]

    var body: some View {
        FlowLayout(spacing: 10, lineSpacing: 2) {
            ForEach(entries) { entry in
                HStack(spacing: 4) {
                    Circle().fill(entry.color).frame(width: 7, height: 7)
                        .overlay(Circle().strokeBorder(Theme.textSecondary.opacity(0.35), lineWidth: 0.5))
                    Text(entry.text).font(.panel(11).monospacedDigit()).foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }
}

/// Lays its views out in a row, left to right, starting another row below whenever the next doesn't fit.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let frames = arrange(subviews, width: proposal.width ?? .infinity)
        let width = frames.map(\.maxX).max() ?? 0
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (view, frame) in zip(subviews, arrange(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return frames
    }
}

/// A figure with what it is underneath: "1.2 MB/s" over "Reading".
struct PanelFigure: View {
    let value: String
    let caption: String
    var color = Theme.textPrimary

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.panel(14, .semibold).monospacedDigit()).foregroundStyle(color).lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(caption).font(.panel(10.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One of the apps using the most: its icon, name and figure. Quit shows while the pointer is over a regular app, and in
/// its context menu: it asks the app to quit, as its own Quit would, so it can ask to save first.
struct ConsumerRow: View {
    let consumer: MonitorReading.Consumer
    let value: String
    let monitor: MonitorModel
    @State private var hovering = false

    var body: some View {
        let quittable = monitor.runningApp(consumer) != nil
        HStack(spacing: 7) {
            Image(nsImage: AppIcons.icon(consumer.app ?? consumer.path))
                .resizable()
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            Text(consumer.name)
                .font(.panel(11.5))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            if hovering, quittable {
                Button("Quit") { monitor.quit(consumer) }
                    .controlSize(.mini)
                    .help("Ask \(consumer.name) to quit, as its own Quit would")
            }
            Text(value)
                .font(.panel(11).monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
        .frame(height: 18)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Quit \(consumer.name)") { monitor.quit(consumer) }.disabled(!quittable)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(consumer.name), \(value)")
        .accessibilityAction(named: "Quit") { if quittable { monitor.quit(consumer) } }
    }
}

/// Apps' icons, kept once read: the panel draws its rows every two seconds.
@MainActor
enum AppIcons {
    private static var known: [String: NSImage] = [:]

    static func icon(_ path: String) -> NSImage {
        if let icon = known[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        if known.count > 200 { known.removeAll() }
        known[path] = icon
        return icon
    }
}

/// A small rounded label for how things stand, in the header.
struct StatusCapsule: View {
    let title: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.panel(11, .semibold)).foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.12)))
        .accessibilityElement(children: .combine)
    }
}

/// A button along the panel's foot.
struct PanelButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.panel(11.5, .medium))
        }
        .controlSize(.small)
    }
}

/// TidyPaws' broom, as drawn in the menu bar, for the panel's header.
struct BroomMark: View {
    var body: some View {
        Image(nsImage: BroomIcon.image(busy: false, description: "TidyPaws"))
            .renderingMode(.template)
            .resizable()
            .frame(width: 17, height: 17)
            .foregroundStyle(Theme.accent)
            .accessibilityHidden(true)
    }
}
