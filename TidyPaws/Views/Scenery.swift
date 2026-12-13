import AppKit
import QuickLookThumbnailing
import SwiftUI
import TidyPawsKit

// What the window's sections are drawn with: a deep gradient behind everything, translucent cards on it, paw-print
// buttons for what to do next, and TidyPaws' pug on a glowing disc.

/// A section's backdrop: a deep gradient, a soft light where the pictures are, and a darker foot. Its colour is the one
/// chosen in Settings ▸ General ▸ Background color, or with Rotating colors on, the section's own.
struct SceneBackdrop: View {
    let page: AppModel.Page
    @AppStorage(BackdropColor.key) private var chosen = BackdropColor.standard
    @AppStorage(BackdropColor.rotatingKey) private var rotating = false

    /// The section's own colours.
    private var own: [Color] {
        switch page {
        case .deepClean: [Theme.deepCleanTop, Theme.deepCleanBottom]
        case .tidyUp: [Theme.tidyUpTop, Theme.tidyUpBottom]
        case .speed: [Theme.speedTop, Theme.speedBottom]
        case .applications: [Theme.applicationsTop, Theme.applicationsBottom]
        case .clutter: [Theme.clutterTop, Theme.clutterBottom]
        case .spaceMap: [Theme.spaceMapTop, Theme.spaceMapBottom]
        case .cloudFolders: [Theme.cloudTop, Theme.cloudBottom]
        case .privacy: [Theme.privacyTop, Theme.privacyBottom]
        case .tools: [Theme.toolsTop, Theme.toolsBottom]
        case .activity: [Theme.activityTop, Theme.activityBottom]
        }
    }

    var body: some View {
        let colors = rotating ? own : chosen.colors
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Theme.glow.opacity(0.2), .clear], center: UnitPoint(x: 0.34, y: 0.42),
                           startRadius: 0, endRadius: 460)
            LinearGradient(colors: [.clear, .black.opacity(0.22)], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

/// The small title at the top of the window, where macOS would put it.
struct SceneTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(Theme.onBackdropSecondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 7)
            .ignoresSafeArea(edges: .top)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// A translucent card on a backdrop.
    func backdropCard(radius: CGFloat = 22) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(Theme.cardFill)
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.06)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
    }
}

/// A line on a backdrop about something that needs attention, on a darker strip so its colour reads.
struct BackdropNote<Action: View>: View {
    let symbol: String
    let text: String
    @ViewBuilder var action: Action

    init(symbol: String, text: String, @ViewBuilder action: () -> Action = { EmptyView() }) {
        self.symbol = symbol
        self.text = text
        self.action = action()
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Theme.onBackdropCaution).font(.body.weight(.semibold))
            Text(text).foregroundStyle(Theme.onBackdrop).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.24))
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1))
        }
    }
}

/// Buttons on a backdrop: frosted, or white for the thing to do.
struct PillButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        PillButton(configuration: configuration, prominent: prominent)
    }
}

private struct PillButton: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(prominent ? Theme.tidyUpBottom : Theme.onBackdrop)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background {
                if prominent {
                    shape.fill(.white.opacity(configuration.isPressed ? 0.8 : 1))
                } else {
                    shape.fill(.white.opacity(configuration.isPressed ? 0.24 : 0.14))
                    shape.strokeBorder(.white.opacity(0.22))
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// A section's icon in the sidebar: its white symbol, or Tidy Up's broom, on frosted glass.
struct SectionIcon: View {
    let page: AppModel.Page
    var selected = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        shape
            .fill(LinearGradient(colors: [.white.opacity(selected ? 0.45 : 0.28), .white.opacity(selected ? 0.16 : 0.08)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.08)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .overlay {
                Group {
                    if let symbol = page.symbol {
                        Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                    } else {
                        SweepingBroom().frame(width: 22, height: 22)
                    }
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            }
            .frame(width: 34, height: 34)
            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
            .accessibilityHidden(true)
    }
}

/// A tick box in TidyPaws' teal, for a toggle: `mixed` when only some of what it stands for is ticked.
struct TickBoxStyle: ToggleStyle {
    var mixed = false

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            TickBox(state: mixed ? .some : configuration.isOn ? .on : .off)
        }
        .buttonStyle(.plain)
    }
}

private struct TickBox: View {
    enum Ticked { case off, on, some }

    let state: Ticked
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        ZStack {
            if state == .off {
                shape.fill(Theme.surface)
                shape.strokeBorder(Theme.textSecondary.opacity(0.55), lineWidth: 1.5)
            } else {
                shape.fill(Theme.tint)
                Image(systemName: state == .on ? "checkmark" : "minus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 18, height: 18)
        .contentShape(shape)
        .opacity(isEnabled ? 1 : 0.35)
    }
}

/// Files' and folders' icons, as Finder shows them: an app's own icon for the folders named after it.
@MainActor
enum FileIcons {
    private static var cache: [String: NSImage] = [:]

    /// The icon of the app an item belongs to, when it names one that's installed, or else the item's own.
    static func icon(_ path: String, app: String? = nil) -> NSImage {
        if let known = cache[path] { return known }
        let name = (path as NSString).lastPathComponent
        let owner = app ?? (RuleScanner.looksLikeBundleID(name) ? name : nil)
        let icon = if let owner, let url = application(owner) {
            NSWorkspace.shared.icon(forFile: url.path)
        } else {
            NSWorkspace.shared.icon(forFile: path)
        }
        cache[path] = icon
        return icon
    }

    /// Where an app is, by bundle ID. The Simulator comes inside Xcode, where Launch Services may not have looked, and
    /// Xcode stands in for it when it isn't there.
    private static func application(_ bundleID: String) -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { return url }
        guard bundleID == "com.apple.iphonesimulator",
              let xcode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") else { return nil }
        let simulator = xcode.appendingPathComponent("Contents/Developer/Applications/Simulator.app")
        return FileManager.default.fileExists(atPath: simulator.path) ? simulator : xcode
    }
}

/// A picture as itself, small, for Similar Images: Quick Look draws it here on this Mac, and the file icon stands in
/// until it has, or if it can't. Similar Images offers only pictures that are on this Mac, so nothing is downloaded.
struct PictureThumbnail: View {
    let path: String
    var size: CGFloat = 48
    @State private var image: NSImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.black.opacity(0.1)))
            } else {
                Image(nsImage: FileIcons.icon(path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
        .task(id: path) { image = await Thumbnails.picture(path, side: size, scale: scale) }
    }
}

/// Quick Look's thumbnails of pictures, remembered while the window is open.
@MainActor
enum Thumbnails {
    private static var cache: [String: NSImage] = [:]
    #if DEBUG
    /// For `-TPSnapshots`: pictures drawn for made-up paths.
    static var standIns: [String: NSImage] = [:]
    #endif

    static func picture(_ path: String, side: CGFloat, scale: CGFloat) async -> NSImage? {
        #if DEBUG
        if let standIn = standIns[path] { return standIn }
        #endif
        let key = "\(Int(side * scale))|\(path)"
        if let known = cache[key] { return known }
        let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: side, height: side),
                                                   scale: scale, representationTypes: .thumbnail)
        guard let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return nil }
        cache[key] = made.nsImage
        return made.nsImage
    }
}
