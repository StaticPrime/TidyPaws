import AppKit
import SwiftUI

/// TidyPaws' colours, each with a light and a dark version. The windows are standard macOS windows; these are what
/// TidyPaws adds: its teal, the panels things sit on, and colours for what needs attention. Every colour words are
/// written in reads at 4.5:1 or better on the canvas and the panels, in light and dark.
enum Theme {
    nonisolated static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: dynamicNS(light: light, dark: dark))
    }

    /// Nonisolated, like the colours it makes: SwiftUI resolves colours on its own threads too.
    nonisolated static func dynamicNS(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? hex(dark) : hex(light)
        }
    }

    nonisolated static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
    }

    /// A colour that lets some of what's behind it through, for laying over glass.
    nonisolated static func wash(light: UInt32, _ lightAlpha: CGFloat, dark: UInt32, _ darkAlpha: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? hex(dark, alpha: darkAlpha)
                : hex(light, alpha: lightAlpha)
        })
    }

    static let canvas = dynamic(light: 0xF3F8F6, dark: 0x191C1B)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x222726)
    static let divider = dynamic(light: 0xDAE6E1, dark: 0x37403D)

    static let textPrimary = dynamic(light: 0x1B1F1E, dark: 0xE4E9E7)
    static let textSecondary = dynamic(light: 0x4E5956, dark: 0xAEB8B4)

    /// TidyPaws' teal, from the logo: for pictures, icons and large fills, never for words (it's 3:1 on white).
    static let accent = dynamic(light: 0x0AA383, dark: 0x2FC9A3)
    /// The teal for words.
    static let accentText = dynamic(light: 0x08705A, dark: 0x5FD9BA)
    /// The window's tint, which buttons are filled with and white words are written on.
    static let tint = dynamic(light: 0x08705A, dark: 0x0C8467)
    static let caution = dynamic(light: 0x945300, dark: 0xF6C26B)
    static let alarm = dynamic(light: 0xBC201E, dark: 0xF28B82)

    // MARK: The menu bar panel

    /// The panel's ground, over its glass: thick enough that words read whatever is behind it.
    static let paneWash = wash(light: 0xFFFFFF, 0.8, dark: 0x1E2221, 0.84)
    /// A section of the panel: a shade off the ground, with a fine edge.
    static let paneCard = wash(light: 0xF3F8F6, 0.85, dark: 0x2A302E, 0.85)
    /// The empty part of a bar, and what's free on a disk.
    static let track = dynamic(light: 0xDCE6E2, dark: 0x3B4441)
    /// A bar's second part, beside the teal: macOS's share of the processor, wired memory.
    static let accentDeep = dynamic(light: 0x075C4A, dark: 0xB3F0E0)
    /// A bar's third part: what macOS could clear, compressed memory.
    static let accentSoft = dynamic(light: 0x8FD6C4, dark: 0x5E8F84)

    // MARK: The window's backdrops

    // The window sits on a deep gradient, the same in light and dark: the one chosen in Settings (BackdropColor), or
    // with Rotating colors on, each section's own, below. On the lightest part,
    // and on a card there (white at 0.08 over it), white words read at 5.6:1 or better and the softer white at 4.9:1.
    // The glow is kept from behind words.

    /// Tidy Up: a deep teal.
    static let tidyUpTop = Color(nsColor: hex(0x0F6452))
    static let tidyUpBottom = Color(nsColor: hex(0x052620))
    /// Deep Clean: a deep green.
    static let deepCleanTop = Color(nsColor: hex(0x2E5A2A))
    static let deepCleanBottom = Color(nsColor: hex(0x0C1F0B))
    /// Speed: a deep berry.
    static let speedTop = Color(nsColor: hex(0x7A1E45))
    static let speedBottom = Color(nsColor: hex(0x290818))
    /// Applications: a deep blue.
    static let applicationsTop = Color(nsColor: hex(0x1A4F7A))
    static let applicationsBottom = Color(nsColor: hex(0x071B2E))
    /// Activity: a deep blue-teal.
    static let activityTop = Color(nsColor: hex(0x0E5566))
    static let activityBottom = Color(nsColor: hex(0x06232B))
    /// Clutter: a deep plum.
    static let clutterTop = Color(nsColor: hex(0x5B2C6F))
    static let clutterBottom = Color(nsColor: hex(0x1F0B27))
    /// Space Map: a deep amber-brown, which the bubbles show up well on.
    static let spaceMapTop = Color(nsColor: hex(0x7A3E12))
    static let spaceMapBottom = Color(nsColor: hex(0x2B1205))
    /// Cloud Folders: a deep indigo.
    static let cloudTop = Color(nsColor: hex(0x2F3F8F))
    static let cloudBottom = Color(nsColor: hex(0x0C1233))
    /// Privacy: a deep violet.
    static let privacyTop = Color(nsColor: hex(0x41307E))
    static let privacyBottom = Color(nsColor: hex(0x140D2B))
    /// Tools: a deep slate.
    static let toolsTop = Color(nsColor: hex(0x34485C))
    static let toolsBottom = Color(nsColor: hex(0x101820))
    /// The light behind the pictures and the big round button.
    static let glow = Color(nsColor: hex(0x2FC9A3))
    /// The big round button: white words on it read at 4.6:1.
    static let buttonTop = Color(nsColor: hex(0x0C8467))
    static let buttonBottom = Color(nsColor: hex(0x08705A))

    /// Words on a backdrop.
    static let onBackdrop = Color.white
    static let onBackdropSecondary = Color.white.opacity(0.88)
    /// What cards on a backdrop are filled with.
    static let cardFill = Color.white.opacity(0.08)
    /// TidyPaws' teal for words on a backdrop or a card on it: 4.5:1 or better on every colour to choose from.
    static let onBackdropAccent = Color(nsColor: hex(0x8FEBD3))
    /// Something that needs attention, on a backdrop or a dark note (5:1 or better); not on a card.
    static let onBackdropCaution = Color(nsColor: hex(0xFFD48A))
    /// The symbol beside something that needs putting right soon, on a backdrop or a card on it (3:1 or better). Never
    /// for words: they stay white.
    static let onBackdropAlarm = Color(nsColor: hex(0xFFA99E))
}
