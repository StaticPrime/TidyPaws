import AppKit

/// TidyPaws' broom for the menu bar, drawn here because the system's symbols have no broom. It's a template image, so
/// macOS colours it to suit the menu bar, as it does symbols.
enum BroomIcon {
    static let size = NSSize(width: 18, height: 18)

    /// `busy`: the bristles drawn in outline, while a scan or clean-up is under way.
    static func image(busy: Bool, description: String) -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            draw(busy: busy)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    /// Draws the broom into the current graphics context, in an 18 × 18 point square: upright, then tipped as if
    /// sweeping.
    static func draw(busy: Bool) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: 9, y: 9)
        context.rotate(by: -32 * .pi / 180)
        context.scaleBy(x: 0.9, y: 0.9)
        context.translateBy(x: -9, y: -9.4)
        NSColor.black.set()

        // The handle and the band that holds the bristles.
        NSBezierPath(roundedRect: NSRect(x: 8.2, y: 9.2, width: 1.6, height: 9.3), xRadius: 0.8, yRadius: 0.8).fill()
        NSBezierPath(roundedRect: NSRect(x: 6.1, y: 7.1, width: 5.8, height: 2.4), xRadius: 0.7, yRadius: 0.7).fill()

        // The bristles, spreading out to a slightly curved edge.
        let bristles = NSBezierPath()
        bristles.move(to: NSPoint(x: 6.5, y: 6.5))
        bristles.line(to: NSPoint(x: 11.5, y: 6.5))
        bristles.line(to: NSPoint(x: 14.8, y: 1.0))
        bristles.curve(to: NSPoint(x: 3.2, y: 1.0), controlPoint1: NSPoint(x: 11.0, y: 0.2),
                       controlPoint2: NSPoint(x: 7.0, y: 0.2))
        bristles.close()
        if busy {
            bristles.lineWidth = 1.2
            bristles.lineJoinStyle = .round
            bristles.stroke()
            return
        }
        bristles.fill()
        // Gaps between bunches of bristles, cut out so they show at any size.
        context.setBlendMode(.clear)
        for (top, bottom) in [(8.0, 6.6), (10.0, 11.4)] {
            let gap = NSBezierPath()
            gap.move(to: NSPoint(x: top, y: 5.6))
            gap.line(to: NSPoint(x: bottom, y: 1.6))
            gap.lineWidth = 0.8
            gap.lineCapStyle = .round
            gap.stroke()
        }
    }
}
