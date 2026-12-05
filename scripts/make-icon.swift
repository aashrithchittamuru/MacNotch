// Draws the MacNotch app icon and writes every size the asset catalog needs.
// Usage: swift scripts/make-icon.swift <AppIcon.appiconset directory>
import AppKit
import SwiftUI

/// Apple-style continuous ("squircle") corners.
func squircle(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: r).cgPath
}

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func drawIcon(_ ctx: CGContext, size s: CGFloat) {
    let u = s / 1024                       // design units: 1024 canvas
    ctx.scaleBy(x: u, y: u)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // macOS icon body: 824×824 rounded square centred on the canvas, with a soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = squircle(body, 186)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(bodyPath); ctx.setFillColor(color(0x0B0B14)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(bodyPath); ctx.clip()
    // Night-sky backdrop.
    let bg = CGGradient(colorsSpace: space, colors: [color(0x2B2F6B), color(0x14152E), color(0x07070D)] as CFArray,
                        locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Warm glow rising from below, like album-art light spilling out of the island.
    let glow = CGGradient(colorsSpace: space, colors: [color(0xFF5E62, 0.55), color(0xFF9966, 0.18), color(0xFF9966, 0)] as CFArray,
                          locations: [0, 0.45, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 60), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 60), endRadius: 620, options: [])
    // Glass sheen across the top.
    let sheen = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.10), color(0xFFFFFF, 0)] as CFArray,
                           locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 640), options: [])
    ctx.restoreGState()

    // Inner hairline so the edge reads on dark Docks.
    ctx.addPath(squircle(body.insetBy(dx: 2, dy: 2), 184))
    ctx.setStrokeColor(color(0xFFFFFF, 0.14)); ctx.setLineWidth(4); ctx.strokePath()

    // Soft bloom of light under the island.
    let bloom = CGGradient(colorsSpace: space, colors: [color(0xFF8A65, 0.22), color(0xFF8A65, 0)] as CFArray, locations: [0, 1])!
    ctx.saveGState()
    ctx.addPath(bodyPath); ctx.clip()
    ctx.drawRadialGradient(bloom, startCenter: CGPoint(x: 512, y: 430), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 430), endRadius: 300, options: [])
    ctx.restoreGState()

    // The island: a black capsule with a subtle rim and shadow.
    let island = CGRect(x: 182, y: 452, width: 660, height: 190)
    let islandPath = CGPath(roundedRect: island, cornerWidth: 95, cornerHeight: 95, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: color(0x000000, 0.6))
    ctx.addPath(islandPath); ctx.setFillColor(color(0x000000)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(CGPath(roundedRect: island.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 93.5, cornerHeight: 93.5, transform: nil))
    ctx.setStrokeColor(color(0xFFFFFF, 0.16)); ctx.setLineWidth(3); ctx.strokePath()

    // Album art on the left.
    let art = CGRect(x: 236, y: 491, width: 112, height: 112)
    ctx.saveGState()
    ctx.addPath(squircle(art, 28)); ctx.clip()
    let artGrad = CGGradient(colorsSpace: space, colors: [color(0xFFB347), color(0xFF5E62), color(0xC2397A)] as CFArray,
                             locations: [0, 0.5, 1])!
    ctx.drawLinearGradient(artGrad, start: CGPoint(x: art.minX, y: art.maxY), end: CGPoint(x: art.maxX, y: art.minY), options: [])
    // A music note on the art.
    let config = NSImage.SymbolConfiguration(pointSize: 64, weight: .semibold)
        .applying(.init(paletteColors: [.white]))
    if let note = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?.withSymbolConfiguration(config),
       let cg = note.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        let w = note.size.width, h = note.size.height
        ctx.draw(cg, in: CGRect(x: art.midX - w / 2, y: art.midY - h / 2, width: w, height: h))
    }
    ctx.restoreGState()

    // Sound bars on the right, gradient like the app's.
    let heights: [CGFloat] = [62, 104, 78, 124, 54]
    let barW: CGFloat = 20, gap: CGFloat = 14
    var x: CGFloat = 788 - CGFloat(heights.count) * barW - CGFloat(heights.count - 1) * gap
    let barGrad = CGGradient(colorsSpace: space, colors: [color(0xFF6A5C), color(0xFFB36B), color(0x5EE6C4)] as CFArray,
                             locations: [0, 0.5, 1])!
    for h in heights {
        let r = CGRect(x: x, y: 547 - h / 2, width: barW, height: h)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil)); ctx.clip()
        ctx.drawLinearGradient(barGrad, start: CGPoint(x: 0, y: 547 - 62), end: CGPoint(x: 0, y: 547 + 62), options: [])
        ctx.restoreGState()
        x += barW + gap
    }

}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = g
    g.cgContext.interpolationQuality = .high
    drawIcon(g.cgContext, size: CGFloat(size))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
var images: [[String: String]] = []
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        try! png(size: px).write(to: dir.appendingPathComponent(name))
        images.append(["idiom": "mac", "scale": "\(scale)x", "size": "\(base)x\(base)", "filename": name])
    }
}
let json: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try! JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
    .write(to: dir.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) icon images to \(dir.path)")
