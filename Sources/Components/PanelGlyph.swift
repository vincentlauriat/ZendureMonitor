import SwiftUI

/// Petit panneau photovoltaïque en losange, avec ses cellules.
struct PanelGlyph: View {
    var color: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let skew = w * 0.22
            let shape = Path { path in
                path.move(to: CGPoint(x: skew, y: 0))
                path.addLine(to: CGPoint(x: w, y: 0))
                path.addLine(to: CGPoint(x: w - skew, y: h))
                path.addLine(to: CGPoint(x: 0, y: h))
                path.closeSubpath()
            }
            ZStack {
                shape.fill(LinearGradient(colors: [color.opacity(0.95), color.opacity(0.55)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.stroke(.white.opacity(0.8), lineWidth: 0.8)
                Path { path in
                    for fraction in [0.33, 0.66] {
                        path.move(to: CGPoint(x: skew + w * fraction * 0.78, y: 0))
                        path.addLine(to: CGPoint(x: w * fraction * 0.78, y: h))
                    }
                    path.move(to: CGPoint(x: skew / 2, y: h / 2))
                    path.addLine(to: CGPoint(x: w - skew / 2, y: h / 2))
                }
                .stroke(.white.opacity(0.45), lineWidth: 0.5)
            }
        }
    }
}

// MARK: - Palette des champs

/// Couleur stable par champ de panneaux, partagée par les réglages et le
/// panneau latéral de SunRoad.
enum ArrayPalette {
    static let colors: [Color] = [.orange, .teal, .purple, .pink, .green, .blue]

    static func color(_ index: Int) -> Color { colors[index % colors.count] }
}

/// Libellé cardinal d'un azimut (0 = nord), pour les réglages et les listes.
enum Cardinal {
    static func label(azimuth: Double) -> String {
        let names = [String(localized: "Nord"), String(localized: "Nord-Est"),
                     String(localized: "Est"), String(localized: "Sud-Est"),
                     String(localized: "Sud"), String(localized: "Sud-Ouest"),
                     String(localized: "Ouest"), String(localized: "Nord-Ouest")]
        var normalized = azimuth.truncatingRemainder(dividingBy: 360)
        if normalized < 0 { normalized += 360 }
        let index = Int((normalized / 45).rounded()) % names.count
        return names[index]
    }
}
