// ArtworkPalette.swift
// Picks the dominant vivid colours from album artwork, brightened so they read
// well on the black notch.

import AppKit
import SwiftUI

enum ArtworkPalette {
    static func colors(from data: Data) -> [Color] {
        guard let cg = NSBitmapImageRep(data: data)?.cgImage else { return ActivityManager.defaultColors }

        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8,
                                  bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return ActivityManager.defaultColors }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        // Hue histogram weighted by how vivid each pixel is.
        let buckets = 12
        var weight = [Double](repeating: 0, count: buckets)
        var sums = [(h: Double, s: Double, b: Double)](repeating: (0, 0, 0), count: buckets)
        var grayBrightness = 0.0, grayCount = 0.0

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let c = NSColor(srgbRed: CGFloat(pixels[i]) / 255, green: CGFloat(pixels[i + 1]) / 255,
                            blue: CGFloat(pixels[i + 2]) / 255, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            if s < 0.2 || b < 0.2 {
                grayBrightness += Double(b); grayCount += 1
                continue
            }
            let score = Double(s * b)
            let k = min(buckets - 1, Int(h * CGFloat(buckets)))
            weight[k] += score
            sums[k].h += Double(h) * score
            sums[k].s += Double(s) * score
            sums[k].b += Double(b) * score
        }

        let ranked = weight.indices.filter { weight[$0] > 0.5 }.sorted { weight[$0] > weight[$1] }
        guard let top = ranked.first else {
            // Black-and-white artwork: use soft greys.
            return [Color(white: 0.95), Color(white: 0.65)]
        }

        func color(_ k: Int, brightnessFloor: Double) -> Color {
            let w = weight[k]
            return Color(hue: sums[k].h / w,
                         saturation: min(1, max(0.45, sums[k].s / w)),
                         brightness: max(brightnessFloor, sums[k].b / w))
        }

        let primary = color(top, brightnessFloor: 0.85)
        // Second colour: next distinct hue, otherwise a lighter version of the first.
        if let second = ranked.dropFirst().first(where: { abs($0 - top) > 1 && abs($0 - top) < buckets - 1 }),
           weight[second] > weight[top] * 0.15 {
            return [primary, color(second, brightnessFloor: 0.8)]
        }
        let w = weight[top]
        return [primary, Color(hue: sums[top].h / w, saturation: 0.35, brightness: 1.0)]
    }
}
