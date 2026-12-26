import SwiftUI
import ZendureCore

/// Les deux façons de montrer l'installation, au choix de l'utilisateur.
enum SceneStyle: String, CaseIterable {
    /// Maison, ciel et soleil à l'heure affichée.
    case sky
    /// Schéma des échanges.
    case flow

    static let key = "sceneStyle"
    var next: SceneStyle { self == .sky ? .flow : .sky }
    var name: String { self == .sky ? String(localized: "Ciel vivant") : String(localized: "Flux animés") }
}

/// L'installation à un instant : qui produit, qui consomme, et l'énergie qui
/// circule. Un seul élément pour VoiceOver, qui en lit le bilan.
struct EnergyScene: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let moment: SceneMoment?
    let sun: SceneSun
    let style: SceneStyle
    /// Nébulosité du décor (0…1).
    var clouds = 0.0
    var wholeHome = true
    /// Rien ne bouge : rendu hors écran, ou dernière mesure trop ancienne.
    var frozen = false
    @Environment(\.scenePaused) private var paused

    var body: some View {
        GeometryReader { proxy in
            let layout = SceneLayout(size: proxy.size, style: style, sun: sun, wholeHome: wholeHome)
            // Sans réseau dessiné, un flux n'en part pas : la tuile « Charge secteur » le dit.
            let flows = (moment?.flows ?? []).filter { wholeHome || ![.gridToBattery, .gridToHome, .homeToGrid].contains($0.link) }
            let still = frozen || paused || reduceMotion || (flows.isEmpty && (style == .flow || sun.daylight > 0))
            ZStack {
                // Rien ne bouge sans énergie qui circule : l'animation s'arrête.
                TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { context in
                    let time = frozen || reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                    Canvas { canvas, size in
                        if style == .sky { SkyPainter(layout: layout, sun: sun, clouds: clouds, level: moment?.level, time: time).draw(&canvas, size) }
                        FlowPainter(layout: layout, flows: flows, time: time, outlined: style == .sky).draw(&canvas)
                    }
                }
                if style == .flow { nodes(layout) } else { labels(layout) }
            }
        }
        .background(style == .flow ? AnyShapeStyle(.background.secondary) : AnyShapeStyle(.clear))
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Installation")
        .accessibilityValue(Self.spoken(moment, wholeHome: wholeHome))
    }

    // MARK: - Étiquettes du ciel

    private func labels(_ layout: SceneLayout) -> some View {
        ZStack {
            if sun.progress != nil {
                SceneChip(title: "Soleil", value: power(moment?.solar)).position(layout.sunLabel)
            }
            SceneChip(title: homeTitle, value: power(moment?.home)).position(x: layout.home.x, y: layout.labelY)
            SceneChip(title: "Batterie", value: level).position(x: layout.battery.x, y: layout.labelY)
            if wholeHome {
                SceneChip(title: gridTitle, value: grid).position(x: layout.grid.x, y: layout.labelY)
            }
        }
    }

    // MARK: - Nœuds du schéma

    private func nodes(_ layout: SceneLayout) -> some View {
        ZStack {
            node("sun.max.fill", "Soleil", power(moment?.solar), Palette.solar, layout.radius).position(layout.sun)
            node("house.fill", homeTitle, power(moment?.home), Palette.home, layout.radius).position(layout.home)
            node("battery.100percent", "Batterie", level, Palette.battery, layout.radius, ring: (moment?.level ?? 0) / 100)
                .position(layout.battery)
            if wholeHome {
                node("bolt.horizontal.fill", gridTitle, grid, Palette.grid, layout.radius).position(layout.grid)
            }
        }
    }

    private func node(_ symbol: String, _ title: LocalizedStringKey, _ value: String, _ color: Color,
                      _ radius: CGFloat, ring: Double = 1) -> some View {
        VStack(spacing: 1) {
            Image(systemName: symbol).font(.system(size: radius * 0.36)).foregroundStyle(color)
            Text(value).font(.system(size: radius * 0.34, weight: .semibold).monospacedDigit())
            Text(title).font(.system(size: max(radius * 0.24, 10))).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, radius * 0.22)
        .frame(width: radius * 2, height: radius * 2)
        .background(Color(uiColor: .systemBackground), in: Circle())
        .overlay { Circle().stroke(color.opacity(0.2), lineWidth: 5) }
        .overlay {
            Circle().trim(from: 0, to: ring).stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }

    // MARK: - Valeurs

    private var homeTitle: LocalizedStringKey { wholeHome ? "Maison" : "Fourni" }
    private var isExporting: Bool { (moment?.export ?? 0) > SceneMoment.threshold }
    private var gridTitle: LocalizedStringKey { isExporting ? "Vers le réseau" : isSurplus ? "Surplus" : "Du réseau" }
    /// Un soutirage au même moment compte davantage que le surplus.
    private var isSurplus: Bool { (moment?.surplus ?? 0) > SceneMoment.threshold && (moment?.grid ?? 0) <= SceneMoment.threshold }
    private var grid: String { power(isExporting ? moment?.export : isSurplus ? moment?.surplus : moment?.grid) }
    private var level: String { moment?.level.map { "\(Int($0.rounded())) %" } ?? "—" }
    private func power(_ watts: Double?) -> String { watts.map { Format.watts(max($0, 0)) } ?? "—" }

    /// « Le soleil charge la batterie. Soleil 1,8 kilowatt, maison 520 watts… »
    static func spoken(_ moment: SceneMoment?, wholeHome: Bool) -> String {
        guard let moment else { return String(localized: "pas encore mesuré") }
        let export = moment.export ?? 0
        let parts: [String?] = [
            moment.solar.map { String(localized: "Soleil \(Spoken.power(max($0, 0)))") },
            moment.home.map { wholeHome ? String(localized: "maison \(Spoken.power($0))")
                : String(localized: "fourni par la batterie et le solaire \(Spoken.power($0))") },
            moment.level.map { String(localized: "batterie \(Spoken.level($0))") },
            export > SceneMoment.threshold ? String(localized: "vers le réseau \(Spoken.power(export))")
                : moment.grid.map { String(localized: "du réseau \(Spoken.power($0))") },
            moment.surplus.flatMap { $0 > SceneMoment.threshold ? String(localized: "surplus \(Spoken.power($0))") : nil },
        ]
        let forecast = moment.kind == .forecast ? String(localized: "Prévu. ") : ""
        return "\(forecast)\(moment.headline). \(parts.compactMap { $0 }.joined(separator: ", "))."
    }
}

extension EnvironmentValues {
    /// Scène recouverte (afficheur en tente) : inutile de l'animer.
    @Entry var scenePaused = false
}

/// Valeur posée sur le décor : fond opaque, lisible sur tous les ciels.
private struct SceneChip: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(spacing: 0) {
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Color(uiColor: .systemBackground).opacity(0.86), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Placement

/// Où se trouvent soleil, maison, batterie et réseau dans la vue.
struct SceneLayout {
    let sun, home, battery, grid: CGPoint
    let sunLabel: CGPoint
    /// Ligne des étiquettes, sous les objets du décor.
    let labelY: CGFloat
    /// Sol du décor, et taille de ses objets.
    let base: CGFloat
    let scale: CGFloat
    /// Rayon d'un nœud du schéma.
    let radius: CGFloat
    let arc: Path
    let isFlow: Bool
    /// Sans Smart CT, le réseau n'est pas connu : il n'est pas dessiné.
    let hasGrid: Bool

    init(size: CGSize, style: SceneStyle, sun state: SceneSun, wholeHome: Bool) {
        let w = size.width, h = size.height
        isFlow = style == .flow
        hasGrid = wholeHome
        base = min(h - 60, h * 0.86)
        labelY = min(h - 30, base + 40)
        scale = min(w / 300, h / 235, 1.7)
        let left = w * 0.1, right = w * 0.9, horizon = base - 12 * scale
        // Le sommet reste sous l'heure affichée en haut à gauche.
        let height = max(horizon - max(h * 0.2, 38), 20)
        func position(_ progress: Double) -> CGPoint {
            CGPoint(x: left + (right - left) * progress, y: horizon - height * sin(.pi * progress))
        }
        arc = Path { path in
            path.move(to: position(0))
            for step in 1...40 { path.addLine(to: position(Double(step) / 40)) }
        }
        radius = min(min(w, h) * 0.16, 62)
        if isFlow {
            let top = max(radius + 14, h * 0.2), bottom = h - radius - 14
            sun = CGPoint(x: w / 2, y: top)
            home = CGPoint(x: w / 2, y: bottom)
            let middle = (top + bottom) / 2
            battery = CGPoint(x: min(w - radius - 14, w * 0.84), y: middle)
            grid = CGPoint(x: max(radius + 14, w * 0.16), y: middle)
            sunLabel = sun
        } else {
            let point = position(state.progress ?? 0.5)
            sun = point
            home = CGPoint(x: w * 0.5, y: base)
            battery = CGPoint(x: w * 0.83, y: base)
            grid = CGPoint(x: w * 0.16, y: base)
            // À gauche du soleil : ses flux partent vers la droite et le bas. Sous
            // l'heure affichée, qui occupe le coin.
            // Au-dessus du soleil quand il est bas : la maison est à côté.
            if point.y > base - 90 * scale {
                sunLabel = CGPoint(x: min(max(point.x, 50), w - 50), y: point.y - 46)
            } else {
                let gap = 64 * min(scale, 1.2)
                sunLabel = CGPoint(x: point.x > w * 0.26 ? point.x - gap : point.x + gap, y: max(point.y, 84))
            }
        }
    }

    /// Trajet d'un flux, d'un objet à l'autre.
    func curve(_ link: SceneMoment.Link) -> (from: CGPoint, control: CGPoint, to: CGPoint) {
        func quad(_ a: CGPoint, _ b: CGPoint, bend: CGPoint) -> (from: CGPoint, control: CGPoint, to: CGPoint) { (a, bend, b) }
        func line(_ a: CGPoint, _ b: CGPoint) -> (from: CGPoint, control: CGPoint, to: CGPoint) {
            (a, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), b)
        }
        if isFlow {
            let center = CGPoint(x: home.x, y: battery.y)
            return switch link {
            case .solarToHome: line(sun, home)
            case .solarToBattery: quad(sun, battery, bend: center)
            case .batteryToHome: quad(battery, home, bend: center)
            case .gridToHome: quad(grid, home, bend: center)
            case .gridToBattery: line(grid, battery)
            case .homeToGrid: quad(home, grid, bend: center)
            }
        }
        let roof = CGPoint(x: home.x, y: base - 66 * scale)
        let top = CGPoint(x: battery.x, y: base - 56 * scale)
        let y = base - 12 * scale, wall = 40 * scale
        return switch link {
        case .solarToHome: quad(sun, roof, bend: CGPoint(x: (sun.x * 0.4 + roof.x * 0.6), y: (sun.y + roof.y) / 2 - 24))
        case .solarToBattery: quad(sun, top, bend: CGPoint(x: max(sun.x, top.x) - 6, y: min(min(sun.y, top.y) + 14, roof.y - 48 * scale)))
        case .batteryToHome: line(CGPoint(x: battery.x - 18 * scale, y: y), CGPoint(x: home.x + wall, y: y))
        case .gridToHome: line(CGPoint(x: grid.x + 14 * scale, y: y), CGPoint(x: home.x - wall, y: y))
        case .homeToGrid: line(CGPoint(x: home.x - wall, y: y), CGPoint(x: grid.x + 14 * scale, y: y))
        case .gridToBattery: quad(CGPoint(x: grid.x + 14 * scale, y: y), CGPoint(x: battery.x - 18 * scale, y: y),
                                  bend: CGPoint(x: home.x, y: base + 14 * scale))
        }
    }
}

// MARK: - Dessin

/// Énergie qui circule : un filet et des points, plus gros quand la puissance monte.
private struct FlowPainter {
    let layout: SceneLayout
    let flows: [(link: SceneMoment.Link, watts: Double)]
    let time: Double
    /// Bord blanc : la couleur se détache aussi bien du ciel que du sol.
    let outlined: Bool

    func draw(_ canvas: inout GraphicsContext) {
        for flow in flows {
            let (from, control, to) = layout.curve(flow.link)
            let color = Self.color(flow.link)
            let strength = min(sqrt(flow.watts / 2500), 1)
            let path = Path { $0.move(to: from); $0.addQuadCurve(to: to, control: control) }
            canvas.stroke(path, with: .color(outlined ? .white.opacity(0.4) : color.opacity(0.22)),
                          style: StrokeStyle(lineWidth: 3 + 5 * strength, lineCap: .round))
            let length = hypot(to.x - from.x, to.y - from.y)
            let count = max(Int(length / 24), 2)
            let radius = 2.5 + 2.5 * strength
            for index in 0..<count {
                let t = ((Double(index) + 0.5) / Double(count) + time * 42 / max(length, 1)).truncatingRemainder(dividingBy: 1)
                let u = 1 - t
                let point = CGPoint(x: u * u * from.x + 2 * u * t * control.x + t * t * to.x,
                                    y: u * u * from.y + 2 * u * t * control.y + t * t * to.y)
                let dot = Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
                // Apparaît au départ, s'efface à l'arrivée.
                canvas.drawLayer { layer in
                    layer.opacity = min(1, min(t, u) * 8)
                    layer.fill(dot, with: .color(color))
                    if outlined { layer.stroke(dot, with: .color(.white), lineWidth: 1) }
                }
            }
        }
    }

    static func color(_ link: SceneMoment.Link) -> Color {
        switch link {
        case .solarToHome, .solarToBattery: Palette.solar
        case .batteryToHome: Palette.battery
        case .gridToHome, .gridToBattery, .homeToGrid: Palette.grid
        }
    }
}

/// Ciel, relief, maison, batterie et pylône à l'heure affichée.
private struct SkyPainter {
    let layout: SceneLayout
    let sun: SceneSun
    let clouds: Double
    let level: Double?
    let time: Double

    private typealias RGB = (Double, Double, Double)
    private func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
        (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
    }
    private func color(_ c: RGB) -> Color { Color(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255) }
    /// Teinte de jour assombrie la nuit.
    private func lit(_ c: RGB) -> Color { color(mix((c.0 * 0.28, c.1 * 0.32, c.2 * 0.48), c, sun.daylight)) }

    func draw(_ canvas: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, base = layout.base, s = layout.scale
        let day = sun.daylight, grey = clouds * 0.8
        let top = mix((9, 14, 44), mix((44, 122, 214), (118, 134, 152), grey), day)
        var low = mix((40, 52, 104), mix((158, 208, 250), (190, 199, 208), grey), day)
        low = mix(low, (255, 158, 96), sun.glow * 0.75 * (1 - clouds * 0.6))
        canvas.fill(Path(CGRect(origin: .zero, size: size)),
                    with: .linearGradient(Gradient(colors: [color(top), color(low)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: base)))
        stars(canvas, size)
        sunOrMoon(canvas, size)
        drawClouds(canvas, size)

        // Relief, puis sol.
        canvas.fill(Path { p in
            p.move(to: CGPoint(x: 0, y: base - 14 * s))
            p.addCurve(to: CGPoint(x: w, y: base - 22 * s), control1: CGPoint(x: w * 0.3, y: base - 58 * s), control2: CGPoint(x: w * 0.65, y: base + 8 * s))
            p.addLine(to: CGPoint(x: w, y: size.height)); p.addLine(to: CGPoint(x: 0, y: size.height)); p.closeSubpath()
        }, with: .color(lit((120, 168, 128))))
        canvas.fill(Path { p in
            p.move(to: CGPoint(x: 0, y: base - 4 * s))
            p.addQuadCurve(to: CGPoint(x: w, y: base - 4 * s), control: CGPoint(x: w / 2, y: base - 12 * s))
            p.addLine(to: CGPoint(x: w, y: size.height)); p.addLine(to: CGPoint(x: 0, y: size.height)); p.closeSubpath()
        }, with: .color(lit((104, 156, 88))))
        if layout.hasGrid { pylon(canvas) }
        house(canvas)
        battery(canvas)
    }

    private func stars(_ canvas: GraphicsContext, _ size: CGSize) {
        let night = (1 - sun.daylight) * (1 - clouds)
        guard night > 0.05 else { return }
        for index in 0..<46 {
            // Positions fixes, tirées de l'indice.
            let x = (Double(index) * 0.618).truncatingRemainder(dividingBy: 1), y = (Double(index) * 0.7549).truncatingRemainder(dividingBy: 1)
            let radius = index % 5 == 0 ? 1.4 : 0.8
            let blink = 0.65 + 0.35 * sin(time * 1.3 + Double(index))
            canvas.fill(Path(ellipseIn: CGRect(x: x * size.width, y: y * (layout.base - 40), width: radius * 2, height: radius * 2)),
                        with: .color(.white.opacity(night * blink)))
        }
    }

    private func sunOrMoon(_ canvas: GraphicsContext, _ size: CGSize) {
        func disc(_ center: CGPoint, _ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        if sun.progress != nil {
            canvas.stroke(layout.arc, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 6]))
            let radius = 15 * min(layout.scale, 1.35), halo = radius * (3.4 + 0.25 * sin(time * 1.5)), veil = 1 - clouds * 0.65
            canvas.fill(disc(layout.sun, halo), with: .radialGradient(
                Gradient(colors: [Color(red: 1, green: 0.87, blue: 0.5).opacity(0.75 * veil), .clear]),
                center: layout.sun, startRadius: radius * 0.6, endRadius: halo))
            canvas.fill(disc(layout.sun, radius), with: .color(Color(red: 1, green: 0.83 - 0.2 * sun.glow, blue: 0.36).opacity(0.45 + 0.55 * veil)))
        } else {
            let center = CGPoint(x: size.width * 0.74, y: max(layout.base * 0.32, 66)), radius = 13 * min(layout.scale, 1.35)
            let moon = disc(center, radius).subtracting(disc(CGPoint(x: center.x + radius * 0.55, y: center.y - radius * 0.3), radius * 0.9))
            canvas.fill(moon, with: .color(Color(red: 0.96, green: 0.94, blue: 0.82).opacity(1 - clouds * 0.6)))
        }
    }

    private func drawClouds(_ canvas: GraphicsContext, _ size: CGSize) {
        guard clouds > 0.12 else { return }
        let spots: [(x: Double, y: Double, scale: Double)] = [(0.2, 0.34, 1), (0.62, 0.22, 1.25), (0.9, 0.42, 0.9), (0.42, 0.5, 0.8), (0.05, 0.55, 0.75)]
        let shade = mix((70, 80, 112), mix((255, 255, 255), (214, 220, 228), clouds), sun.daylight)
        for spot in spots.prefix(Int((clouds * 5).rounded(.up))) {
            // Dérive lente, d'un bord à l'autre.
            let x = ((spot.x + time * 0.004).truncatingRemainder(dividingBy: 1.3) - 0.15) * size.width
            let y = spot.y * layout.base, r = 15 * spot.scale * layout.scale
            var cloud = Path(roundedRect: CGRect(x: x - r * 2, y: y - r * 0.3, width: r * 4.4, height: r), cornerRadius: r / 2)
            for (dx, dy, k) in [(-0.9, -0.45, 0.75), (0.15, -0.8, 1.05), (1.2, -0.4, 0.7)] {
                cloud = cloud.union(Path(ellipseIn: CGRect(x: x + (dx - k) * r, y: y + (dy - k) * r + r * 0.4, width: 2 * k * r, height: 2 * k * r)))
            }
            canvas.fill(cloud, with: .color(color(shade).opacity(0.55 + 0.35 * clouds)))
        }
    }

    private func house(_ canvas: GraphicsContext) {
        let x = layout.home.x, y = layout.base, s = layout.scale
        func rect(_ dx: CGFloat, _ dy: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x + dx * s, y: y - dy * s, width: w * s, height: h * s) }
        canvas.fill(Path(rect(-38, 36, 76, 36)), with: .color(lit((250, 240, 224))))
        // Toit, couvert de panneaux.
        let roof = Path { p in
            p.move(to: CGPoint(x: x - 48 * s, y: y - 34 * s)); p.addLine(to: CGPoint(x: x - 28 * s, y: y - 66 * s))
            p.addLine(to: CGPoint(x: x + 28 * s, y: y - 66 * s)); p.addLine(to: CGPoint(x: x + 48 * s, y: y - 34 * s)); p.closeSubpath()
        }
        canvas.fill(roof, with: .color(lit((176, 84, 60))))
        for row in 0..<2 {
            for column in 0..<4 {
                func point(_ u: Double, _ v: Double) -> CGPoint {
                    let half = (27 + 16 * v) * s
                    return CGPoint(x: x + (u * 2 - 1) * half, y: y - (62 - 24 * v) * s)
                }
                let u0 = Double(column) / 4 + 0.012, u1 = Double(column + 1) / 4 - 0.012, v0 = Double(row) / 2 + 0.03, v1 = Double(row + 1) / 2 - 0.03
                let panel = Path { p in
                    p.move(to: point(u0, v0)); p.addLine(to: point(u1, v0)); p.addLine(to: point(u1, v1)); p.addLine(to: point(u0, v1)); p.closeSubpath()
                }
                canvas.fill(panel, with: .linearGradient(Gradient(colors: [lit((92, 138, 206)), lit((26, 54, 112))]),
                                                         startPoint: point(u0, v0), endPoint: point(u1, v1)))
            }
        }
        // Fenêtres allumées quand le jour baisse.
        let window = color(mix((255, 206, 112), (168, 208, 236), sun.daylight))
        for dx in [-29.0, 15.0] {
            canvas.fill(Path(roundedRect: rect(dx, 27, 14, 14), cornerRadius: 2 * s), with: .color(window))
        }
        canvas.fill(Path(roundedRect: rect(-7, 25, 14, 25), cornerRadius: 2 * s), with: .color(lit((132, 82, 60))))
    }

    private func battery(_ canvas: GraphicsContext) {
        let s = layout.scale
        let frame = CGRect(x: layout.battery.x - 17 * s, y: layout.base - 52 * s, width: 34 * s, height: 52 * s)
        canvas.fill(Path(roundedRect: frame, cornerRadius: 6 * s), with: .color(lit((244, 246, 248))))
        let inner = frame.insetBy(dx: 4 * s, dy: 4 * s)
        canvas.fill(Path(roundedRect: inner, cornerRadius: 3 * s), with: .color(lit((206, 212, 218))))
        let height = inner.height * min(max((level ?? 0) / 100, 0), 1)
        canvas.fill(Path(roundedRect: CGRect(x: inner.minX, y: inner.maxY - height, width: inner.width, height: height), cornerRadius: 3 * s),
                    with: .color(Color(red: 0.2, green: 0.7, blue: 0.36)))
    }

    private func pylon(_ canvas: GraphicsContext) {
        let x = layout.grid.x, y = layout.base, s = layout.scale
        let path = Path { p in
            func line(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat)) {
                p.move(to: CGPoint(x: x + a.0 * s, y: y - a.1 * s)); p.addLine(to: CGPoint(x: x + b.0 * s, y: y - b.1 * s))
            }
            line((-10, 0), (-2, 64)); line((10, 0), (2, 64)); line((-2, 64), (2, 64))
            line((-18, 52), (18, 52)); line((-14, 40), (14, 40))
            line((-9, 8), (6, 28)); line((9, 8), (-6, 28)); line((-6, 28), (4, 46)); line((6, 28), (-4, 46))
        }
        canvas.stroke(path, with: .color(lit((86, 96, 108))), style: StrokeStyle(lineWidth: 2 * s, lineCap: .round))
    }
}
