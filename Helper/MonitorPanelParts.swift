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

    /// "2h 15m", where there's little room.
    static func briefMinutes(_ minutes: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = [.hour, .minute]
        return formatter.string(from: TimeInterval(max(minutes, 1) * 60)) ?? ""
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

/// Words on the panel, in the softer white.
struct PanelNote: View {
    let text: String
    var color = PanelLook.secondary

    init(_ text: String, color: Color = PanelLook.secondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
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
        HStack(spacing: 10) {
            Image(nsImage: AppIcons.icon(consumer.app ?? consumer.path))
                .resizable()
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
            Text(consumer.name)
                .font(.system(size: 13))
                .foregroundStyle(PanelLook.text)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            if hovering, quittable {
                Button("Quit") { monitor.quit(consumer) }
                    .buttonStyle(PanelPillStyle())
                    .help("Ask \(consumer.name) to quit, as its own Quit would")
            }
            Text(value)
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(PanelLook.secondary)
                .lineLimit(1)
        }
        .frame(height: 30)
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

/// TidyPaws' broom, as drawn in the menu bar.
struct BroomMark: View {
    var color = PanelLook.accent

    var body: some View {
        Image(nsImage: BroomIcon.image(busy: false, description: "TidyPaws"))
            .renderingMode(.template)
            .resizable()
            .frame(width: 16, height: 16)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}
