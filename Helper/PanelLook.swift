import SwiftUI

/// The menu bar panel's look: a deep teal-blue backdrop, the same in light and dark as the window's sections are, with
/// translucent cards on it and TidyPaws' teal in its charts.
///
/// Contrast, worked out on the backdrop's lightest part with a card (white at 0.08) over it: white words read at 8.6:1,
/// the softer white at 5.5:1, the teal for words at 5.7:1, amber at 6.1:1 and coral at 4.7:1. On a tile that's
/// selected or under the pointer (white at 0.14) they read at 7.2, 4.8, 4.8, 5.1 and 3.9:1, so no words on a tile are
/// coral: there it's for bars only. The glow sits behind the pug and the details' chart, away from small words.
enum PanelLook {
    static let top = Color(nsColor: Theme.hex(0x0B4450))
    static let bottom = Color(nsColor: Theme.hex(0x061A22))

    static let text = Color.white
    static let secondary = Color.white.opacity(0.74)
    /// TidyPaws' teal for words.
    static let accent = Color(nsColor: Theme.hex(0x7FE5CB))
    static let caution = Color(nsColor: Theme.hex(0xFFD48A))
    static let alarm = Color(nsColor: Theme.hex(0xFFA99E))

    static let card = Color.white.opacity(0.08)
    static let cardRaised = Color.white.opacity(0.14)
    static let line = Color.white.opacity(0.1)

    // Charts' colours: pictures only, each 3:1 or better on a card.
    static let teal = Color(nsColor: Theme.hex(0x2FC9A3))
    static let mint = Color(nsColor: Theme.hex(0xB3F0E0))
    static let sky = Color(nsColor: Theme.hex(0x6CB8F0))
    static let track = Color.white.opacity(0.13)

    /// Big figures and titles, rounded as the window's are.
    static func figure(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// The panel's backdrop: the gradient, and a soft light where the pug sits.
struct PanelBackdrop: View {
    /// Where the light is, or nil for none.
    var glow: UnitPoint? = UnitPoint(x: 0.86, y: 0.06)

    var body: some View {
        ZStack {
            LinearGradient(colors: [PanelLook.top, PanelLook.bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let glow {
                RadialGradient(colors: [Theme.glow.opacity(0.2), .clear], center: glow, startRadius: 0, endRadius: 120)
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// A translucent card on the panel's backdrop; `raised` for a tile under the pointer or selected, `ring` to outline
    /// the selected one.
    func panelCard(radius: CGFloat = 16, raised: Bool = false, ring: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(raised ? PanelLook.cardRaised : PanelLook.card)
            if let ring {
                shape.strokeBorder(ring, lineWidth: 2)
            } else {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.05)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
        }
    }
}

/// One part of a ring or bar: how much, in what colour.
struct ChartPart {
    var value: Double
    var color: Color
}

/// A ring in parts, each a share of the whole, from the top, clockwise, on its empty track.
struct RingChart<Center: View>: View {
    let parts: [ChartPart]
    let whole: Double
    var lineWidth: CGFloat = 18
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            Circle().stroke(PanelLook.track, lineWidth: lineWidth)
            ForEach(Array(spans.enumerated()), id: \.offset) { _, span in
                Circle()
                    .trim(from: span.from, to: span.to)
                    .stroke(span.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            center
        }
        .padding(lineWidth / 2)
        .accessibilityElement(children: .combine)
    }

    /// Where each part starts and ends, with a hairline between parts.
    private var spans: [(from: CGFloat, to: CGFloat, color: Color)] {
        guard whole > 0 else { return [] }
        var start: CGFloat = 0
        var spans: [(CGFloat, CGFloat, Color)] = []
        for part in parts where part.value.isFinite && part.value > 0 {
            let share = CGFloat(min(part.value / whole, 1))
            let end = min(start + share, 1)
            let gap: CGFloat = spans.isEmpty && end < 1 ? 0 : 0.004
            if end - start > gap { spans.append((start + gap, end, part.color)) }
            start = end
        }
        return spans
    }
}

/// A ring of short strokes, lit up to `fraction`: a battery's charge.
struct SegmentRing<Center: View>: View {
    let fraction: Double
    var color = PanelLook.teal
    var segments = 44
    var lineWidth: CGFloat = 20
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            ForEach(0 ..< segments, id: \.self) { index in
                let step = 1 / CGFloat(segments)
                Circle()
                    .trim(from: CGFloat(index) * step + step * 0.14, to: CGFloat(index + 1) * step - step * 0.14)
                    .stroke(Double(index) < fraction * Double(segments) - 0.5 ? color : PanelLook.track,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            center
        }
        .padding(lineWidth / 2)
        .accessibilityElement(children: .combine)
    }
}

/// A thin bar in parts, on its track: a disk's space, a battery's charge.
struct PanelBar: View {
    let parts: [ChartPart]
    let whole: Double
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    Rectangle().fill(part.color)
                        .frame(width: whole > 0 && part.value > 0 ? geometry.size.width * CGFloat(min(part.value / whole, 1)) : 0)
                }
                Spacer(minLength: 0)
            }
            .background(PanelLook.track)
            .clipShape(Capsule())
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Readings over the last few minutes, as lines from left (oldest) to right (now), each with a soft fill under it.
/// `stacked` piles each line on those before it, as a processor's apps and macOS add up to how busy it is.
struct HistoryChart: View {
    struct Series {
        var values: [Double]
        var color: Color
    }

    let series: [Series]
    /// The top of the chart; nil fits it to the highest reading.
    var ceiling: Double?
    var stacked = false
    /// How many readings fit across, so a chart that has only just started fills from the right.
    var span = MonitorHistory.length
    var grid = false

    var body: some View {
        Canvas { context, size in
            if grid {
                for row in 1 ..< 4 {
                    let y = size.height * CGFloat(row) / 4
                    context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                                   with: .color(PanelLook.line), lineWidth: 1)
                }
            }
            let lines = stacked ? piled : series.map(\.values)
            let top = max(ceiling ?? (lines.flatMap { $0 }.max() ?? 0) * 1.15, 0.000_001)
            // Drawn last first, so the first series sits in front.
            for (index, values) in lines.enumerated().reversed() where values.count > 1 {
                let color = series[index].color
                let step = size.width / CGFloat(max(span - 1, 1))
                let start = size.width - step * CGFloat(values.count - 1)
                let points = values.enumerated().map { offset, value in
                    CGPoint(x: start + step * CGFloat(offset),
                            y: size.height - size.height * CGFloat(min(max(value, 0) / top, 1)))
                }
                var line = Path()
                line.addLines(points)
                var area = line
                area.addLine(to: CGPoint(x: points.last!.x, y: size.height))
                area.addLine(to: CGPoint(x: points[0].x, y: size.height))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.45), color.opacity(0.04)]),
                                                         startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }

    /// Each series added to those before it.
    private var piled: [[Double]] {
        var total: [Double] = []
        return series.map { item in
            total = item.values.enumerated().map { index, value in (index < total.count ? total[index] : 0) + value }
            return total
        }
    }
}

/// A figure's colour mark and name over the figure: a chart's key.
struct KeyFigure: View {
    let color: Color
    let name: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(color).frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 0.5))
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 12.5)).foregroundStyle(PanelLook.secondary)
                Text(value).font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundStyle(PanelLook.text)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A symbol on a rounded tile in one of TidyPaws' colours, for a panel tile or card.
struct PanelIcon: View {
    let symbol: String
    var palette = TilePalette.teal
    var size: CGFloat = 30

    var body: some View {
        IconTile(symbol: symbol, palette: palette, size: size)
    }
}

/// A plain button on the backdrop: white words, frosted behind.
struct PanelPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(PanelLook.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(.white.opacity(configuration.isPressed ? 0.24 : 0.14)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.22)))
            .contentShape(Capsule())
    }
}

/// A square button with a symbol, along the panel's foot.
struct PanelSquareStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(PanelLook.text)
            .frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.white.opacity(configuration.isPressed ? 0.24 : 0.12)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.16)))
            .contentShape(Rectangle())
    }
}
