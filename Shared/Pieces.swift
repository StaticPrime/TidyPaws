import SwiftUI
import TidyPawsKit

// What the window's sections and the menu bar panel both draw with: paw-print buttons for what to do next, icon
// tiles in TidyPaws' colours, and the pug on its glowing disc.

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
    /// The menu bar panel's size, a step smaller than a window's.
    var compact = false
    let action: () -> Void

    init(_ title: String, symbol: String = "pawprint.fill", look: Look = .white, busy: Bool = false,
         compact: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.look = look
        self.busy = busy
        self.compact = compact
        self.action = action
    }

    var body: some View {
        Button(action: action) { Text(title) }
            .buttonStyle(PawButtonStyle(symbol: symbol, look: look, busy: busy, compact: compact))
    }
}

private struct PawButtonStyle: ButtonStyle {
    let symbol: String
    let look: PawButton.Look
    let busy: Bool
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        PawCapsule(label: configuration.label, symbol: symbol, look: look, busy: busy, compact: compact,
                   pressed: configuration.isPressed)
    }
}

private struct PawCapsule<Label: View>: View {
    let label: Label
    let symbol: String
    let look: PawButton.Look
    let busy: Bool
    let compact: Bool
    let pressed: Bool
    @Environment(\.isEnabled) private var isEnabled

    private var ink: Color { look == .white ? Theme.tidyUpBottom : .white }

    var body: some View {
        HStack(spacing: compact ? 7 : 9) {
            if busy {
                ProgressView().controlSize(.small).tint(ink)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: compact ? 12 : 15, weight: .bold))
                    .foregroundStyle(look == .white ? Theme.buttonBottom : .white)
            }
            label.font(.system(size: compact ? 13.5 : 16, weight: .semibold, design: .rounded))
                .lineLimit(1)
        }
        // A paw button is as wide as what it says, and never wraps.
        .fixedSize()
        .foregroundStyle(ink)
        .padding(.horizontal, compact ? 16 : 24)
        .frame(minWidth: compact ? 0 : 120, minHeight: compact ? 34 : 46)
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
