import AppKit
import SwiftUI

/// Décor de la scène Soleil : des neutres proches des fonds de l'app, en clair
/// comme en sombre, pour que seules les teintes d'énergie ressortent.
struct SunRoadPalette {
    let ground: NSColor
    let building: NSColor
    let road: NSColor
    let footpath: NSColor
    private let night, dusk, day: (top: NSColor, horizon: NSColor)
    private let overcast: NSColor

    init(_ scheme: ColorScheme) {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        if scheme == .light {
            ground = rgb(0.83, 0.85, 0.82)
            building = rgb(0.96, 0.96, 0.95)
            road = rgb(0.72, 0.74, 0.75)
            footpath = rgb(0.78, 0.78, 0.75)
            night = (rgb(0.16, 0.20, 0.34), rgb(0.33, 0.38, 0.52))
            dusk = (rgb(0.55, 0.62, 0.78), rgb(0.97, 0.82, 0.68))
            day = (rgb(0.60, 0.77, 0.93), rgb(0.91, 0.95, 0.98))
            overcast = rgb(0.80, 0.82, 0.85)
        } else {
            ground = rgb(0.25, 0.28, 0.29)
            building = rgb(0.56, 0.59, 0.64)
            road = rgb(0.17, 0.18, 0.20)
            footpath = rgb(0.31, 0.32, 0.32)
            night = (rgb(0.04, 0.05, 0.09), rgb(0.09, 0.11, 0.17))
            dusk = (rgb(0.12, 0.15, 0.26), rgb(0.46, 0.30, 0.25))
            day = (rgb(0.11, 0.20, 0.34), rgb(0.29, 0.39, 0.50))
            overcast = rgb(0.24, 0.26, 0.29)
        }
    }

    /// Nuit → aube ou crépuscule → plein jour, voilé par les nuages.
    func sky(daylight: Double, cloud: Double) -> (top: NSColor, horizon: NSColor) {
        func mix(_ a: NSColor, _ b: NSColor, _ t: Double) -> NSColor { a.blended(withFraction: t, of: b) ?? a }
        let from = daylight < 0.5 ? night : dusk
        let to = daylight < 0.5 ? dusk : day
        let t = daylight < 0.5 ? daylight * 2 : (daylight - 0.5) * 2
        let veil = 0.7 * cloud * daylight   // la nuit reste la nuit
        return (mix(mix(from.top, to.top, t), overcast, veil),
                mix(mix(from.horizon, to.horizon, t), overcast, veil))
    }

    static func gradient(top: NSColor, bottom: NSColor) -> NSImage {
        image(width: 4, height: 256) { context, size in
            let gradient = CGGradient(colorsSpace: nil, colors: [bottom.cgColor, bottom.cgColor, top.cgColor] as CFArray,
                                      locations: [0, 0.45, 1])
            if let gradient {
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
    }

    /// Lueur ronde autour du soleil (mélange additif : le noir disparaît).
    static func halo(_ color: NSColor) -> NSImage {
        image(width: 128, height: 128) { context, size in
            context.setFillColor(NSColor.black.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            let inner = color.blended(withFraction: 0.45, of: .black) ?? color
            let middle = color.blended(withFraction: 0.88, of: .black) ?? color
            let gradient = CGGradient(colorsSpace: nil,
                                      colors: [inner.cgColor, middle.cgColor, NSColor.black.cgColor] as CFArray,
                                      locations: [0, 0.4, 1])
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            if let gradient {
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                           endCenter: center, endRadius: size.width / 2, options: [])
            }
        }
    }

    private static func image(width: Int, height: Int, draw: (CGContext, CGSize) -> Void) -> NSImage {
        let size = CGSize(width: width, height: height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return NSImage(size: size) }
        draw(context, size)
        return context.makeImage().map { NSImage(cgImage: $0, size: size) } ?? NSImage(size: size)
    }
}
