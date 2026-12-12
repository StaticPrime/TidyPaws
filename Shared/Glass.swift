import AppKit
import SwiftUI

/// Glass for TidyPaws: Liquid Glass where macOS has it (26 and later), and frosted glass where it doesn't. macOS
/// draws both more solidly when Reduce Transparency is on.
extension View {
    /// A panel of glass behind the view.
    @ViewBuilder func glassPanel(radius: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26, *) {
            // The glass goes behind what's on the panel, not round it, which keeps words and pictures their own colours.
            // The whole panel still takes clicks: some panels are buttons.
            background { Color.clear.glassEffect(.regular, in: shape) }.contentShape(shape)
        } else {
            // Frosted, with enough of the old white panel over it to stand out and keep words crisp.
            background {
                shape.fill(.regularMaterial)
                shape.fill(Theme.surface.opacity(0.55))
            }
            .overlay(shape.strokeBorder(Theme.divider))
            .contentShape(shape)
        }
    }

    /// A button of glass; `prominent` for the one that matters most.
    @ViewBuilder func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if prominent {
                buttonStyle(.glassProminent).buttonBorderShape(.capsule)
            } else {
                buttonStyle(PlainGlassButtonStyle())
            }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }

    /// A window's frosted glass behind what's in it, so what's behind the window shows through softly.
    func glassBackdrop() -> some View {
        background { Backdrop().ignoresSafeArea() }
    }

    /// Glass for something that floats over other apps, as the menu bar panel does: Liquid Glass, or before it frosted
    /// glass that stays frosted while another app is in front, washed so its words read over anything.
    func floatingGlass() -> some View {
        background { FloatingGround().ignoresSafeArea() }
    }
}

extension NSWindow {
    /// Lets the glass of what's in it fill the whole window, its title bar too.
    func wearGlass() {
        styleMask.insert(.fullSizeContentView)
        titlebarAppearsTransparent = true
        isOpaque = false
        backgroundColor = .clear
    }
}

private struct FloatingGround: View {
    var body: some View {
        if #available(macOS 26, *) {
            Rectangle().fill(Theme.paneWash).glassEffect(.regular, in: Rectangle())
        } else {
            FrostedWindow(alwaysActive: true).overlay(Theme.paneWash)
        }
    }
}

/// A button with glass behind its label. In place of `.glass`, which can leave the buttons of a scrolling page blank,
/// and turns them all teal with the window's tint.
@available(macOS 26, *)
private struct PlainGlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { PlainGlassButton(configuration: configuration) }
}

@available(macOS 26, *)
private struct PlainGlassButton: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .padding(.horizontal, controlSize == .large ? 14 : 10)
            .padding(.vertical, controlSize == .large ? 6 : 3)
            .background { Color.clear.glassEffect(.regular.interactive(), in: Capsule()) }
            .contentShape(Capsule())
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
    }
}

/// The frosted window, with a wash of TidyPaws' own pale teal so words stay easy to read over anything.
private struct Backdrop: View {
    var body: some View {
        FrostedWindow().overlay(Theme.canvas.opacity(0.55))
    }
}

private struct FrostedWindow: NSViewRepresentable {
    /// Frosted even while TidyPaws isn't the app in front, for what floats over other apps.
    var alwaysActive = false

    func makeNSView(context _: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = alwaysActive ? .active : .followsWindowActiveState
        return view
    }

    func updateNSView(_: NSVisualEffectView, context _: Context) {}
}
