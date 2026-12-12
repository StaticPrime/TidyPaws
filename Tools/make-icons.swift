#!/usr/bin/env swift
// Makes TidyPaws' pictures from the mascot artwork: the app icon at every size macOS needs, the About window's logo
// and the pug the window shows.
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

/// The icon: a pale mint rounded square on the macOS grid (an 824-point body in 1024, with a 100-point margin), and
/// the pug on it.
func icon(size: Int) -> CGImage {
    let context = canvas(size, size)
    context.interpolationQuality = .high
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: color(0x064D3D, 0.30))
    context.addPath(shape)
    context.setFillColor(color(0xCDEFE4))
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.addPath(shape)
    context.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                              colors: [color(0xEFFBF6), color(0xB4E9D8)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
    context.restoreGState()
    let art = pug(width: 1024)
    let width: CGFloat = 760
    let height = width * CGFloat(art.height) / CGFloat(art.width)
    context.draw(art, in: CGRect(x: (1024 - width) / 2, y: 140, width: width, height: height))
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
