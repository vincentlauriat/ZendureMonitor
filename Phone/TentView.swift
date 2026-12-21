import SwiftUI
import ZendureCore

/// iPhone Duo posé en tente (fermé, en paysage) : afficheur permanent, gros
/// chiffres lisibles de loin, sans veille tant qu'il est à l'écran.
struct TentView: View {
    let now: CollectorNow?
    let status: NowModel.Status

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
            .accessibilityValue(now?.soc.map { "\(Int($0.rounded())) %" } ?? "inconnue")

            VStack(alignment: .leading, spacing: 14) {
                figure("sun.max.fill", Palette.solar, now.map { Format.watts($0.solar) })
                figure("house.fill", Palette.home, now.map { Format.watts($0.home) })
                figure("bolt.horizontal.fill", Palette.grid, now?.gridToHome.map { Format.watts($0) })
                if case .live = status {} else {
                    StatusPill(status: status, updatedAt: nil)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func figure(_ symbol: String, _ color: Color, _ value: String?) -> some View {
        Label {
            Text(value ?? "—").font(.system(size: 34, weight: .semibold).monospacedDigit())
        } icon: {
            Image(systemName: symbol).foregroundStyle(color).font(.system(size: 28))
        }
        .accessibilityElement(children: .combine)
    }
}
