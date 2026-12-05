// Draws the background of the MacNotch disk-image window: an arrow from the app
// to Applications, and a line on how to open it the first time.
// Usage: swift scripts/make-dmg-background.swift <output.png> <scale>
// The window is 660×400 points; the app icon sits at (170, 200), Applications at (490, 200).
import AppKit

let args = CommandLine.arguments
let out = URL(fileURLWithPath: args.count > 1 ? args[1] : "background.png")
let scale = CGFloat(args.count > 2 ? Double(args[2]) ?? 1 : 1)
let W: CGFloat = 660, H: CGFloat = 400

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)   // points, so Finder shows @2x crisply
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Soft light backdrop (Finder draws icon labels in dark text).
NSGradient(colors: [color(0xF7F6FC), color(0xECEAF7)])!.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)
// A faint warm glow under the app, echoing the icon.
NSGradient(colors: [color(0xFF8A65, 0.13), color(0xFF8A65, 0)])!
    .draw(fromCenter: NSPoint(x: 170, y: H - 200), radius: 0, toCenter: NSPoint(x: 170, y: H - 200), radius: 105, options: [])

// Title.
func text(_ s: String, size: CGFloat, weight: NSFont.Weight, color c: NSColor, y: CGFloat) {
    let para = NSMutableParagraphStyle(); para.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                .foregroundColor: c, .paragraphStyle: para]
    NSAttributedString(string: s, attributes: attrs).draw(in: NSRect(x: 0, y: H - y - size * 1.4, width: W, height: size * 1.6))
}
text("Install MacNotch", size: 22, weight: .bold, color: color(0x1C1B2E), y: 34)
text("Drag MacNotch onto the Applications folder", size: 13, weight: .regular, color: color(0x5A5873), y: 70)

// Arrow from the app to Applications.
let arrowY = H - 200
let path = NSBezierPath()
path.move(to: NSPoint(x: 262, y: arrowY))
path.line(to: NSPoint(x: 388, y: arrowY))
path.lineWidth = 6
path.lineCapStyle = .round
color(0x8C86B8).setStroke()
path.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: 400, y: arrowY))
head.line(to: NSPoint(x: 382, y: arrowY + 14))
head.line(to: NSPoint(x: 382, y: arrowY - 14))
head.close()
color(0x8C86B8).setFill()
head.fill()

// First-launch help at the bottom.
let box = NSRect(x: 60, y: 24, width: W - 120, height: 58)
color(0xFFFFFF, 0.7).setFill()
NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
text("Opening it for the first time? macOS blocks apps that aren't notarized by Apple.", size: 11.5,
     weight: .medium, color: color(0x3B3955), y: H - 68)
text("Go to System Settings › Privacy & Security and click “Open Anyway”.", size: 11.5,
     weight: .regular, color: color(0x5A5873), y: H - 50)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: out)
