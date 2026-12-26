import SwiftUI
import ZendureCore

/// La scène, l'heure qu'elle montre et ses commandes : rejouer, revenir à
/// maintenant, changer de style. Seule cette vue suit le curseur.
struct SceneCard: View {
    @AppStorage(SceneStyle.key) private var style = SceneStyle.sky
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let cursor: SceneCursor
    /// Instant à montrer ; nil = maintenant.
    let moment: (Date?) -> SceneMoment?
    var latitude: Double?
    var longitude: Double?
    var clouds: (Date) -> Double = { _ in 0 }
    var wholeHome = true
    /// Le relevé ne répond plus : la dernière mesure, à son heure et sans mouvement.
    var isStale = false
    @Environment(\.scenePaused) private var paused
    /// Heure du décor quand l'instant est « maintenant » (démonstration : midi).
    var decorNow: Date?
    /// Période que rejoue le bouton ; nil sans rien à rejouer.
    var replay: ClosedRange<Date>?
    /// Imposé par les rendus hors écran.
    var forcedStyle: SceneStyle?

    var body: some View {
        let moment = moment(cursor.date)
        let date = moment?.date ?? Date()
        let style = forcedStyle ?? style
        EnergyScene(moment: moment, sun: SceneSun(at: cursor.date == nil ? decorNow ?? date : date, latitude: latitude, longitude: longitude,
                                                  solar: moment?.solar), style: style,
                    clouds: clouds(date), wholeHome: wholeHome, frozen: forcedStyle != nil || (isStale && moment?.kind == .live))
            // Le schéma a son soleil en haut : l'heure passe dans le coin libre du bas.
            .overlay(alignment: style == .sky ? .topLeading : .bottomLeading) {
                caption(moment, wraps: style == .flow).padding(10)
            }
            .overlay(alignment: .topTrailing) { controls(style).padding(4) }
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: style)
            .onDisappear { cursor.leave() }
            .onChange(of: paused) { cursor.leave() }
    }

    private func caption(_ moment: SceneMoment?, wraps: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Coin étroit du schéma : l'heure seule.
            Text(verbatim: time(moment, short: wraps)).font(.subheadline.weight(.semibold).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(verbatim: (wraps ? prefix(moment) : "") + (moment?.headline ?? String(localized: "En attente de mesures")))
                .font(.caption2).foregroundStyle(.secondary)
                .lineLimit(wraps ? 3 : 1)
        }
        .fixedSize(horizontal: !wraps, vertical: true)
        .frame(maxWidth: wraps ? 92 : nil, alignment: .leading)
        .padding(.horizontal, wraps ? 4 : 10).padding(.vertical, 5)
        .background(Color(uiColor: .systemBackground).opacity(wraps ? 0 : 0.86), in: RoundedRectangle(cornerRadius: 12))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heure affichée")
        .accessibilityValue(time(moment))
    }

    private func time(_ moment: SceneMoment?, short: Bool = false) -> String {
        guard let moment, cursor.date != nil || isStale || moment.kind == .forecast else { return String(localized: "Maintenant") }
        if cursor.date == nil, moment.kind == .forecast {
            return short ? String(localized: "Maintenant") : String(localized: "Maintenant · prévu")
        }
        if moment.kind == .live {
            guard isStale else { return String(localized: "Maintenant") }
            let last = ProjectionsContent.time(moment.date)
            return short ? last : String(localized: "Dernière mesure · \(last)")
        }
        let clock = ProjectionsContent.clock(moment.date, from: Date())
        if short { return clock }
        return moment.kind == .forecast ? String(localized: "\(clock) · prévu") : String(localized: "\(clock) · mesuré")
    }

    /// Ce que l'heure seule ne dit pas, dans le coin étroit du schéma.
    private func prefix(_ moment: SceneMoment?) -> String {
        switch moment?.kind {
        case .forecast: String(localized: "Prévu. ")
        case .live where isStale: String(localized: "Dernière mesure. ")
        default: ""
        }
    }

    private func controls(_ style: SceneStyle) -> some View {
        HStack(spacing: 0) {
            if cursor.date != nil {
                button("Revenir à maintenant", "arrow.uturn.backward") { cursor.reset() }
            } else if let replay, replay.upperBound.timeIntervalSince(replay.lowerBound) > 1800 {
                button("Rejouer", "play.fill") {
                    cursor.play(replay, seconds: replay.upperBound.timeIntervalSince(replay.lowerBound) > 90_000 ? 16 : 10)
                }
            }
            button("Changer de style", style == .sky ? "point.3.connected.trianglepath.dotted" : "sun.horizon.fill") { self.style = style.next }
                .accessibilityValue(style.name)
        }
    }

    private func button(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 34, height: 34)
                .background(Color(uiColor: .systemBackground).opacity(0.86), in: Circle())
                // Cible de 44 pt autour d'un rond plus discret.
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// Repère vertical à l'heure du curseur, posé sur une courbe.
struct SceneCursorLine: View {
    let cursor: SceneCursor
    /// Abscisse d'une date dans la vue ; nil hors de la courbe.
    let x: (Date) -> CGFloat?
    /// Ordonnée du point suivi ; nil sans point.
    var y: (Date) -> CGFloat? = { _ in nil }
    let plot: CGRect
    var color = Color.primary

    var body: some View {
        if let date = cursor.date, let x = x(date), x >= 0, x <= plot.width {
            Path { $0.move(to: CGPoint(x: plot.minX + x, y: plot.minY)); $0.addLine(to: CGPoint(x: plot.minX + x, y: plot.maxY)) }
                .stroke(Color.primary.opacity(0.7), lineWidth: 1.5)
            if let y = y(date) {
                Circle().fill(color).stroke(Color(uiColor: .systemBackground), lineWidth: 2.5)
                    .frame(width: 14, height: 14)
                    .position(x: plot.minX + x, y: plot.minY + y)
            }
        }
    }
}
