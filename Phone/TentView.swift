import SwiftUI
import ZendureCore

/// iPhone Duo posé en tente (fermé, en paysage) : afficheur permanent, gros
/// chiffres lisibles de loin, sans veille tant qu'il est à l'écran.
struct TentView: View {
    let now: CollectorNow?
    let status: NowModel.Status
    var wholeHome = true
    var silentDevices = 0

    var body: some View {
        HStack(spacing: 28) {
            ZStack {
                Circle().stroke(Palette.battery.opacity(0.2), lineWidth: 16)
                Circle()
                    .trim(from: 0, to: (now?.soc ?? 0) / 100)
                    .stroke(Palette.battery, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(now?.soc.map { "\(Int($0.rounded())) %" } ?? "—")
                    .font(.system(size: 44, weight: .semibold).monospacedDigit())
            }
            .frame(width: 170, height: 170)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Batterie")
            .accessibilityValue(now.map { Spoken.level($0.soc) } ?? Self.notYetMeasured)

            VStack(alignment: .leading, spacing: 14) {
                figure("Solaire", "sun.max.fill", Palette.solar, now?.solar)
                figure(wholeHome ? "Maison" : "Fourni par la batterie et le solaire", "house.fill", Palette.home, now?.home)
                if wholeHome { figure("Du réseau", "bolt.horizontal.fill", Palette.grid, now?.gridToHome) }
                if let note = MeasuresScreen.silence(silentDevices) {
                    Label(note, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.secondary)
                }
                if case .live = status {} else {
                    StatusPill(status: status, updatedAt: nil)
                }
            }
        }
        // L'état prend toute la largeur : sans marge, l'anneau touche le bord.
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Chiffres à taille fixe, déjà lisibles de loin : seul l'état s'agrandit,
        // plafonné pour tenir sous eux dans une vue de moins de 450 pt de haut.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func figure(_ title: LocalizedStringKey, _ symbol: String, _ color: Color, _ watts: Double?) -> some View {
        Label {
            Text(watts.map { Format.watts($0) } ?? "—").font(.system(size: 34, weight: .semibold).monospacedDigit())
        } icon: {
            Image(systemName: symbol).foregroundStyle(color).font(.system(size: 28))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(watts.map { Spoken.power($0) }
                            ?? (now == nil ? Self.notYetMeasured : String(localized: "non mesuré")))
    }

    /// Avant le premier relevé (comme les tuiles de « Maintenant »).
    private static var notYetMeasured: String { String(localized: "pas encore mesuré") }
}
