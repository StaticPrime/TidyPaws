import SwiftUI

/// A broom sweeping, with dust puffing up from the floor in front of its bristles: Tidy Up's icon. Drawn here, as the
/// menu bar's broom is, because the system's symbols have no broom. It takes the foreground style, as a symbol does.
struct SweepingBroom: View {
    var body: some View {
        Canvas { context, size in
            let unit = min(size.width, size.height) / 24
            context.translateBy(x: (size.width - 24 * unit) / 2, y: (size.height - 24 * unit) / 2)
            context.scaleBy(x: unit, y: unit)
            Self.draw(in: &context)
        }
        .accessibilityHidden(true)
    }

    /// Draws into a 24 × 24 square, y downwards.
    static func draw(in context: inout GraphicsContext) {
        let floor = 21.8
        let ink = GraphicsContext.Shading.foreground

        // The floor.
        var line = Path()
        line.move(to: CGPoint(x: 2.2, y: floor))
        line.addLine(to: CGPoint(x: 22.6, y: floor))
        context.stroke(line, with: ink, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))

        // The broom, drawn upright with its bristles' tips at the origin, then tipped as it sweeps to the left: the
        // back of the bristles stays on the floor, and the front lifts.
        var broom = context
        broom.translateBy(x: 13.4, y: floor - 3.9)
        broom.rotate(by: .degrees(34))
        broom.fill(Path(roundedRect: CGRect(x: -1.2, y: -20.5, width: 2.4, height: 12), cornerRadius: 1.2), with: ink)
        broom.fill(Path(roundedRect: CGRect(x: -3.7, y: -9.9, width: 7.4, height: 3.1), cornerRadius: 0.9), with: ink)
        var bristles = Path()
        bristles.move(to: CGPoint(x: -3.2, y: -6.3))
        bristles.addLine(to: CGPoint(x: 3.2, y: -6.3))
        bristles.addLine(to: CGPoint(x: 5.8, y: 0))
        bristles.addQuadCurve(to: CGPoint(x: -5.8, y: 0), control: CGPoint(x: 0, y: 1.2))
        bristles.closeSubpath()
        broom.fill(bristles, with: ink)
        // Gaps between bunches of bristles, cut out so they show at any size.
        broom.blendMode = .destinationOut
        for (top, bottom) in [(-1.1, -2.4), (1.1, 2.4)] {
            var gap = Path()
            gap.move(to: CGPoint(x: top, y: -5.2))
            gap.addLine(to: CGPoint(x: bottom, y: -1.2))
            broom.stroke(gap, with: .color(.black), style: StrokeStyle(lineWidth: 1.0, lineCap: .round))
        }

        // Dust puffing up from the floor ahead of the bristles, smaller and fainter as it rises.
        for (x, y, radius, opacity) in [(6.4, floor - 2.6, 2.8, 1.0), (3.7, floor - 6.9, 2.0, 0.8), (2.6, floor - 10.8, 1.4, 0.6)] {
            var puff = context
            puff.opacity = opacity
            puff.fill(Self.puff(x: x, y: y, radius: radius), with: ink)
        }
        // And flecks kicked up off the bristles' front edge.
        for (x, y, radius) in [(7.4, floor - 9.6, 0.65), (10.4, floor - 10.6, 0.5)] {
            var fleck = context
            fleck.opacity = 0.7
            fleck.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: ink)
        }
    }

    /// A little cloud of dust: three round puffs on a flat base.
    private static func puff(x: Double, y: Double, radius r: Double) -> Path {
        var path = Path()
        path.addEllipse(in: CGRect(x: x - r * 1.05, y: y - r * 0.55, width: r * 1.3, height: r * 1.3))
        path.addEllipse(in: CGRect(x: x - r * 0.6, y: y - r, width: r * 1.5, height: r * 1.5))
        path.addEllipse(in: CGRect(x: x - r * 0.05, y: y - r * 0.5, width: r * 1.2, height: r * 1.2))
        return path
    }
}
