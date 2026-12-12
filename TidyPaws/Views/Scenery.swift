import AppKit
import QuickLookThumbnailing
import SwiftUI
import TidyPawsKit

// What the window's sections are drawn with: a deep gradient behind everything, translucent cards on it, paw-print
// buttons for what to do next, and TidyPaws' pug on a glowing disc.

/// A section's backdrop: a deep gradient, a soft light where the pictures are, and a darker foot.
struct SceneBackdrop: View {
    let page: AppModel.Page

    var body: some View {
        let colors = switch page {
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

/// The one thing to do next in a section, such as Scan, Stop or Clean: a capsule with a paw print, set beside what it
/// acts on. `busy` swaps the paw for a spinner, while a scan or clean-up is under way.
struct PawButton: View {
    enum Look {
        /// White on a backdrop: the thing to do.
        case white
        /// Frosted on a backdrop: for Stop.
        case frosted
        /// TidyPaws' teal, on a light or dark panel.
        case teal
    }

    let title: String
    var symbol = "pawprint.fill"
    var look = Look.white
    var busy = false
    let action: () -> Void

    init(_ title: String, symbol: String = "pawprint.fill", look: Look = .white, busy: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.look = look
        self.busy = busy
        self.action = action
    }

    var body: some View {
        Button(action: action) { Text(title) }
            .buttonStyle(PawButtonStyle(symbol: symbol, look: look, busy: busy))
    }
}

private struct PawButtonStyle: ButtonStyle {
    let symbol: String
    let look: PawButton.Look
    let busy: Bool

    func makeBody(configuration: Configuration) -> some View {
        PawCapsule(label: configuration.label, symbol: symbol, look: look, busy: busy, pressed: configuration.isPressed)
    }
}

private struct PawCapsule<Label: View>: View {
    let label: Label
    let symbol: String
    let look: PawButton.Look
    let busy: Bool
    let pressed: Bool
    @Environment(\.isEnabled) private var isEnabled

    private var ink: Color { look == .white ? Theme.tidyUpBottom : .white }

    var body: some View {
        HStack(spacing: 9) {
            if busy {
                ProgressView().controlSize(.small).tint(ink)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(look == .white ? Theme.buttonBottom : .white)
            }
            label.font(.system(size: 16, weight: .semibold, design: .rounded))
                .lineLimit(1)
        }
        // A paw button is as wide as what it says, and never wraps.
        .fixedSize()
        .foregroundStyle(ink)
        .padding(.horizontal, 24)
        .frame(minWidth: 120, minHeight: 46)
        .background { background }
        .contentShape(Capsule())
        .scaleEffect(pressed ? 0.97 : 1)
        .opacity(isEnabled ? 1 : 0.5)
        .animation(.spring(duration: 0.2), value: pressed)
    }

    @ViewBuilder private var background: some View {
        switch look {
        case .white:
            Capsule().fill(.white.opacity(pressed ? 0.85 : 1))
                .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
        case .frosted:
            Capsule().fill(.white.opacity(pressed ? 0.24 : 0.14))
            Capsule().strokeBorder(.white.opacity(0.26))
        case .teal:
            Capsule().fill(LinearGradient(colors: [Theme.buttonTop, Theme.buttonBottom], startPoint: .top, endPoint: .bottom))
                .opacity(pressed ? 0.85 : 1)
                .shadow(color: Theme.buttonBottom.opacity(0.3), radius: 6, y: 3)
        }
    }
}

/// A rounded tile with a white symbol on it, in one of TidyPaws' colours: for kinds of junk.
struct IconTile: View {
    let symbol: String
    var palette = TilePalette.teal
    var size: CGFloat = 34

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        shape
            .fill(LinearGradient(colors: [palette.top, palette.bottom], startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.05)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
            }
            .frame(width: size, height: size)
            .shadow(color: palette.bottom.opacity(0.35), radius: size * 0.1, y: size * 0.05)
            .accessibilityHidden(true)
    }
}

/// The colours tiles come in. Pictures only: no words are written on them.
struct TilePalette {
    let top: Color
    let bottom: Color

    private init(_ top: UInt32, _ bottom: UInt32) {
        self.top = Color(nsColor: Theme.hex(top))
        self.bottom = Color(nsColor: Theme.hex(bottom))
    }

    static let teal = TilePalette(0x3AD4AE, 0x0A8F72)
    static let blue = TilePalette(0x62BBF7, 0x1F6FD1)
    static let amber = TilePalette(0xFFC85E, 0xDE8512)
    static let coral = TilePalette(0xFF927C, 0xD4473A)
    static let violet = TilePalette(0xB9A0FF, 0x6B4ED6)
    static let green = TilePalette(0x95DE70, 0x3B9A39)

    private static let all = [teal, blue, amber, coral, violet, green]

    /// The nth colour, so the kinds in one tool each have their own.
    static func at(_ index: Int) -> TilePalette { all[index % all.count] }

    /// Each tool's own colour, the same wherever it's shown.
    static func of(_ tool: Tool) -> TilePalette { at(Tool.allCases.firstIndex(of: tool) ?? 0) }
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

/// TidyPaws' pug on a glowing glass disc: the picture a section opens with. `busy` sends sparkles round it.
struct PugDisc: View {
    var size: CGFloat = 300
    var busy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.glow.opacity(0.32))
                .frame(width: size * 1.05, height: size * 1.05)
                .blur(radius: size * 0.16)
            Circle()
                .fill(RadialGradient(colors: [.white.opacity(0.3), .white.opacity(0.06)], center: UnitPoint(x: 0.35, y: 0.28),
                                     startRadius: 0, endRadius: size * 0.7))
                .overlay {
                    Circle().strokeBorder(AngularGradient(colors: [.white.opacity(0.8), .white.opacity(0.1), .white.opacity(0.45),
                                                                   .white.opacity(0.05), .white.opacity(0.8)],
                                                          center: .center), lineWidth: 2)
                }
                .overlay {
                    Circle().inset(by: size * 0.07).strokeBorder(.white.opacity(0.14), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.35), radius: size * 0.08, y: size * 0.05)
            if busy { sparkles }
            Pug(size: size * 0.74)
                .offset(y: size * 0.02)
                .shadow(color: .black.opacity(0.25), radius: 8, y: 6)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var sparkles: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) / 6
            ZStack {
                ForEach(0 ..< 3) { index in
                    Image(systemName: "sparkle")
                        .font(.system(size: size * (index == 0 ? 0.09 : 0.06), weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .offset(y: -size * 0.53)
                        .rotationEffect(.degrees(turn * 360 + Double(index) * 120))
                }
            }
        }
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
