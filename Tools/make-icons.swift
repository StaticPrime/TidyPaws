#!/usr/bin/env swift
// Makes TidyPaws' pictures: the app icon at every size macOS needs, drawn here, and from the mascot artwork the About
// window's logo and the pug the window shows.
// Usage: swift Tools/make-icons.swift Artwork/TidyPaws-mascot.png Shared/Assets.xcassets
import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count == 2, let mascot = NSImage(contentsOfFile: arguments[0]),
      let source = mascot.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("usage: swift Tools/make-icons.swift MASCOT.png ASSETS.xcassets")
    exit(2)
}
let assets = URL(fileURLWithPath: arguments[1])

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// The pug with its broom, without the wordmark beneath: the rows above it, in the artwork's own pixels from the top.
/// The broom's bristles reach into the wordmark, so their tips fade out over the last rows.
let pugRect = CGRect(x: 60, y: 20, width: 1134, height: 916)
let fadeRows: CGFloat = 26

func canvas(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func png(_ image: CGImage) -> Data {
    NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
}

/// The pug, faded out at the bottom, `width` pixels wide.
func pug(width: Int) -> CGImage {
    let crop = source.cropping(to: pugRect)!
    let height = Int((CGFloat(width) * pugRect.height / pugRect.width).rounded())
    let context = canvas(width, height)
    context.interpolationQuality = .high
    context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
    // Fade the last rows (the bottom, as Core Graphics counts from it) to clear.
    let fade = fadeRows * CGFloat(width) / pugRect.width
    context.setBlendMode(.destinationIn)
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                              colors: [color(0, 0), color(0, 1)] as CFArray, locations: [0, 1])!
    context.clip(to: CGRect(x: 0, y: 0, width: CGFloat(width), height: fade))
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: fade), options: [])
    return context.makeImage()!
}

/// The whole mascot, wordmark and all, `size` pixels square.
func logo(size: Int) -> CGImage {
    let context = canvas(size, size)
    context.interpolationQuality = .high
    context.draw(source, in: CGRect(x: 0, y: 0, width: size, height: size))
    return context.makeImage()!
}

/// The icon's colours: the body's pale mint gradient (top, bottom), its base fill and the shade its shadows take, and
/// TidyPaws' teal.
let body = (top: UInt32(0xEFFBF6), bottom: UInt32(0xB4E9D8), base: UInt32(0xCDEFE4), shade: UInt32(0x064D3D))
let teal = (main: UInt32(0x0AA383), light: UInt32(0x2FC9A3))

func gradient(_ colors: [UInt32]) -> CGGradient {
    let locations = colors.indices.map { CGFloat($0) / CGFloat(max(colors.count - 1, 1)) }
    return CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors.map { color($0) } as CFArray,
                      locations: locations)!
}

/// Fills `path` with `colors` running from `start` to `end`.
func fill(_ context: CGContext, _ path: CGPath, _ colors: [UInt32], from start: CGPoint, to end: CGPoint) {
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(gradient(colors), start: start, end: end, options: [.drawsBeforeStartLocation,
                                                                                   .drawsAfterEndLocation])
    context.restoreGState()
}

/// Sets a shadow `y` points up, so a negative `y` falls below. Core Graphics doesn't scale shadows with the drawing,
/// so they're scaled here to the size being drawn.
func shadow(_ context: CGContext, _ hex: UInt32, _ alpha: CGFloat, blur: CGFloat, y: CGFloat) {
    let scale = context.ctm.a
    context.setShadow(offset: CGSize(width: 0, height: y * scale), blur: blur * scale, color: color(hex, alpha))
}

func roundedRect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: radius, cornerHeight: radius,
           transform: nil)
}

/// A four-pointed sparkle, `radius` from its middle to each point.
func sparkle(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
    // Its points at the top, right, bottom and left, joined by curves pulled in close to the middle.
    let points: [(x: CGFloat, y: CGFloat)] = [(0, -1), (1, 0), (0, 1), (-1, 0), (0, -1)]
    let pinch = radius * 0.16
    let path = CGMutablePath()
    path.move(to: CGPoint(x: center.x, y: center.y - radius))
    for (last, point) in zip(points, points.dropFirst()) {
        path.addQuadCurve(to: CGPoint(x: center.x + point.x * radius, y: center.y + point.y * radius),
                          control: CGPoint(x: center.x + (last.x + point.x) * pinch,
                                           y: center.y + (last.y + point.y) * pinch))
    }
    path.closeSubpath()
    return path
}

/// The icon, drawn in a 1024-point design space with a top-left origin, as every PuggleSoft icon is: a pale mint
/// rounded square on the macOS grid (an 824-point body with a 100-point margin), a display and a small desktop box in
/// front of it, sparkles for a freshly cleaned Mac, and the paw. Sizes under 128 leave out the finer details.
func icon(size: Int) -> CGImage {
    let context = canvas(size, size)
    let detailed = size >= 128
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: CGFloat(size) / 1024, y: -CGFloat(size) / 1024)

    // Body.
    let shape = roundedRect(100, 100, 824, 824, 186)
    context.saveGState()
    shadow(context, body.shade, 0.30, blur: 22, y: -10)
    context.addPath(shape)
    context.setFillColor(color(body.base))
    context.fillPath()
    context.restoreGState()
    fill(context, shape, [body.top, body.bottom], from: CGPoint(x: 0, y: 100), to: CGPoint(x: 0, y: 924))

    // The display's stand: a neck and a foot in brushed aluminium, with a soft shadow on the desk.
    context.saveGState()
    context.setFillColor(color(body.shade, 0.16))
    context.addEllipse(in: CGRect(x: 356, y: 694, width: 290, height: 38))
    context.fillPath()
    context.restoreGState()
    let neck = roundedRect(449, 600, 104, 100, 6)
    fill(context, neck, [0xAEB8BC, 0xE9EEF0, 0xC3CCD0, 0xA3AEB3], from: CGPoint(x: 449, y: 0),
         to: CGPoint(x: 553, y: 0))
    let foot = roundedRect(371, 692, 260, 28, 14)
    fill(context, foot, [0xF3F6F7, 0xB7C1C5], from: CGPoint(x: 0, y: 692), to: CGPoint(x: 0, y: 720))

    // The display: a graphite frame round a bright, clean teal screen. Small sizes get a thicker frame.
    let frame = CGRect(x: 206, y: 240, width: 590, height: 376)
    let framePath = roundedRect(frame.minX, frame.minY, frame.width, frame.height, 42)
    context.saveGState()
    shadow(context, body.shade, 0.34, blur: 24, y: -12)
    context.addPath(framePath)
    context.setFillColor(color(0x1B2426))
    context.fillPath()
    context.restoreGState()
    fill(context, framePath, [0x3A4648, 0x151C1E], from: CGPoint(x: 0, y: frame.minY), to: CGPoint(x: 0, y: frame.maxY))
    let glass = frame.insetBy(dx: detailed ? 24 : 36, dy: detailed ? 24 : 36)
    let screen = roundedRect(glass.minX, glass.minY, glass.width, glass.height, detailed ? 20 : 12)
    fill(context, screen, [0x9CEFD7, teal.light, teal.main], from: CGPoint(x: glass.minX + 80, y: glass.minY),
         to: CGPoint(x: glass.maxX - 80, y: glass.maxY))
    if detailed {
        // A glassy reflection across the screen's upper left, and a thin streak beside it.
        context.saveGState()
        context.addPath(screen)
        context.clip()
        let glare = CGMutablePath()
        glare.addLines(between: [CGPoint(x: glass.minX, y: glass.minY), CGPoint(x: glass.minX + 320, y: glass.minY),
                                 CGPoint(x: glass.minX + 80, y: glass.maxY), CGPoint(x: glass.minX, y: glass.maxY)])
        context.addPath(glare)
        context.setFillColor(color(0xFFFFFF, 0.16))
        context.fillPath()
        let streak = CGMutablePath()
        streak.addLines(between: [CGPoint(x: glass.minX + 356, y: glass.minY),
                                  CGPoint(x: glass.minX + 388, y: glass.minY),
                                  CGPoint(x: glass.minX + 148, y: glass.maxY),
                                  CGPoint(x: glass.minX + 116, y: glass.maxY)])
        context.addPath(streak)
        context.setFillColor(color(0xFFFFFF, 0.10))
        context.fillPath()
        context.restoreGState()
    }

    // A small desktop box in front: a low, rounded, square aluminium box seen a little from above.
    context.saveGState()
    context.setFillColor(color(body.shade, 0.18))
    context.addEllipse(in: CGRect(x: 580, y: 756, width: 266, height: 34))
    context.fillPath()
    context.restoreGState()
    let box = roundedRect(590, 654, 244, 118, 26)
    context.saveGState()
    shadow(context, body.shade, 0.30, blur: 14, y: -6)
    context.addPath(box)
    context.setFillColor(color(0xB9C3C7))
    context.fillPath()
    context.restoreGState()
    fill(context, box, [0xD5DCDF, 0xA2ADB2], from: CGPoint(x: 0, y: 702), to: CGPoint(x: 0, y: 772))
    // Its top, catching the light, and the edge where it meets the front.
    context.saveGState()
    context.addPath(box)
    context.clip()
    fill(context, CGPath(rect: CGRect(x: 590, y: 654, width: 244, height: 48), transform: nil), [0xFDFEFE, 0xE3E9EB],
         from: CGPoint(x: 0, y: 654), to: CGPoint(x: 0, y: 702))
    context.setFillColor(color(0xFFFFFF, 0.85))
    context.fill(CGRect(x: 590, y: 701, width: 244, height: 3))
    if detailed {
        // The dark foot it stands on.
        context.setFillColor(color(0x5B666B, 0.55))
        context.fill(CGRect(x: 590, y: 762, width: 244, height: 10))
    }
    context.restoreGState()
    if detailed {
        // Its power light.
        context.setFillColor(color(0xFFFFFF, 0.95))
        context.addEllipse(in: CGRect(x: 790, y: 730, width: 13, height: 13))
        context.fillPath()
    }

    // Sparkles round the display: it's clean.
    var sparkles = [(CGPoint(x: 794, y: 238), CGFloat(88)), (CGPoint(x: 212, y: 206), CGFloat(54))]
    if detailed { sparkles.append((CGPoint(x: 868, y: 414), 30)) }
    for (center, radius) in sparkles {
        let star = sparkle(center, radius)
        context.saveGState()
        shadow(context, body.shade, 0.28, blur: 10, y: -4)
        context.addPath(star)
        context.setStrokeColor(.white)
        context.setLineWidth(radius * 0.26)
        context.setLineJoin(.round)
        context.strokePath()
        context.restoreGState()
        fill(context, star, [teal.light, teal.main], from: CGPoint(x: 0, y: center.y - radius),
             to: CGPoint(x: 0, y: center.y + radius))
    }

    // Paw print badge on the left, overlapping the display's lower-left side, as on every PuggleSoft icon.
    let center = CGPoint(x: 322, y: 724)
    let pads = [
        CGRect(x: center.x - 92, y: center.y - 30, width: 184, height: 150),
        CGRect(x: center.x - 152, y: center.y - 112, width: 70, height: 88),
        CGRect(x: center.x - 82, y: center.y - 168, width: 72, height: 92),
        CGRect(x: center.x + 10, y: center.y - 168, width: 72, height: 92),
        CGRect(x: center.x + 82, y: center.y - 112, width: 70, height: 88),
    ]
    context.saveGState()
    shadow(context, 0x7C2D12, 0.25, blur: 12, y: -6)
    context.setFillColor(.white)
    for pad in pads {
        context.addEllipse(in: pad.insetBy(dx: -18, dy: -18))
        context.fillPath()
    }
    context.restoreGState()
    context.setFillColor(color(0xFFB020))
    for pad in pads {
        context.addEllipse(in: pad)
        context.fillPath()
    }
    return context.makeImage()!
}

func write(_ data: Data, _ path: String) {
    let url = assets.appendingPathComponent(path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! data.write(to: url)
}

func contents(_ object: [String: Any], _ folder: String) {
    var object = object
    object["info"] = ["author": "xcode", "version": 1]
    let json = try! JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    write(json, folder + "/Contents.json")
}

contents([:], ".")

let sizes: [(points: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2),
                                          (512, 1), (512, 2)]
var icons: [[String: String]] = []
for (points, scale) in sizes {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    write(png(icon(size: points * scale)), "AppIcon.appiconset/" + name)
    icons.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
}
contents(["images": icons], "AppIcon.appiconset")

write(png(logo(size: 240)), "AboutLogo.imageset/AboutLogo.png")
write(png(logo(size: 480)), "AboutLogo.imageset/AboutLogo@2x.png")
contents(["images": [["idiom": "universal", "scale": "1x", "filename": "AboutLogo.png"],
                     ["idiom": "universal", "scale": "2x", "filename": "AboutLogo@2x.png"]]], "AboutLogo.imageset")

write(png(pug(width: 520)), "Pug.imageset/pug.png")
contents(["images": [["idiom": "universal", "filename": "pug.png"]]], "Pug.imageset")

// The window's tint (Theme.tint), so standard controls match it.
func component(_ hex: UInt32, _ shift: UInt32) -> String { String(format: "0x%02X", (hex >> shift) & 0xFF) }
func colorEntry(_ hex: UInt32, dark: Bool) -> [String: Any] {
    var entry: [String: Any] = ["idiom": "universal",
                                "color": ["color-space": "srgb", "components": ["red": component(hex, 16),
                                                                                "green": component(hex, 8),
                                                                                "blue": component(hex, 0),
                                                                                "alpha": "1.000"]]]
    if dark { entry["appearances"] = [["appearance": "luminosity", "value": "dark"]] }
    return entry
}
contents(["colors": [colorEntry(0x08705A, dark: false), colorEntry(0x0C8467, dark: true)]], "AccentColor.colorset")
print("Wrote the app icon, the About logo, the pug and the accent colour to \(assets.path)")
