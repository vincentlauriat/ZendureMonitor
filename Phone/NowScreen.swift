import SwiftUI
import ZendureCore

/// « Maintenant » : une colonne quand l'iPhone Duo est fermé (ou sur un iPhone),
/// deux panneaux quand il est ouvert — les chiffres d'un côté du pli, la
/// courbe du jour de l'autre. Mise en page par la largeur, jamais par la posture
/// (recommandation Apple) ; le pli ne sert qu'à placer la séparation.
struct NowScreen: View {
    @Environment(NowModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingSettings = false
    /// Dernier pli publié, avec la taille de vue pour laquelle il vaut.
    @State private var lastFold: (size: CGSize, frame: CGRect)?

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                content(in: proxy)
            }
            .onGeometryChange(for: FoldSample.self) { FoldSample(size: $0.size, frame: foldFrame(in: $0)) } action: { sample in
                if let frame = sample.frame { lastFold = (sample.size, frame) }
            }
            .navigationTitle("Maintenant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Réglages", systemImage: "gearshape") { showingSettings = true }
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsSheet().environment(model)
            }
        }
        // Relevé au premier plan seulement : la tâche s'arrête en arrière-plan.
        .task(id: scenePhase == .active ? model.server : nil) {
            guard scenePhase == .active else { return }
            await model.run()
        }
        .onAppear { if !model.isConfigured { showingSettings = true } }
    }

    @ViewBuilder
    private func content(in proxy: GeometryProxy) -> some View {
        if proxy.size.width >= 600 {
            // Le système ne publie pas toujours le pli (premier passage, écran à plat) :
            // garder le dernier connu évite que la séparation saute.
            // Écran à plat ou premier passage : bande de 40 pt au centre de la
            // fenêtre (marges de sécurité comprises), là où se trouve la charnière.
            let insets = proxy.safeAreaInsets
            let center = (insets.leading + proxy.size.width + insets.trailing) / 2 - insets.leading
            let remembered = lastFold.flatMap { $0.size == proxy.size ? $0.frame : nil }
            let fold = foldFrame(in: proxy) ?? remembered
                ?? CGRect(x: center - 20, y: 0, width: 40, height: proxy.size.height)
            let leading = fold.minX
            let gap = fold.width + 24
            let trailing = max(0, proxy.size.width - fold.maxX - 12)
            HStack(alignment: .top, spacing: gap) {
                ScrollView { figures.padding(.leading) }
                    .frame(width: max(0, leading - 12))
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        DayChart(curves: model.curves, height: 320)
                        DeviceList(now: model.now)
                    }
                    .padding(.trailing)
                }
                .frame(width: trailing)
            }
        } else {
            ScrollView {
                VStack(spacing: 16) {
                    figures
                    DayChart(curves: model.curves, height: 180)
                }
                .padding(.horizontal)
            }
        }
    }

    private var figures: some View {
        VStack(spacing: 14) {
            StatusPill(status: model.status, updatedAt: model.updatedAt)
            BatteryHero(now: model.now)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                Tile(title: "Solaire", value: model.now.map { Format.watts($0.solar) },
                     symbol: "sun.max.fill", color: Palette.solar)
                Tile(title: "Maison", value: model.now.map { Format.watts($0.home) },
                     symbol: "house.fill", color: Palette.home)
                Tile(title: gridTitle, value: gridValue, symbol: "bolt.horizontal.fill",
                     color: Palette.grid)
                Tile(title: "Autosuffisance", value: model.selfSufficiency.map { Format.percent($0) },
                     symbol: "leaf.fill", color: .green, caption: "depuis minuit")
            }
        }
    }

    private var gridTitle: LocalizedStringKey {
        guard let now = model.now else { return "Réseau" }
        if let export = now.exportToGrid, export > 1 { return "Vers le réseau" }
        return now.gridToHome == nil ? "Réseau" : "Du réseau"
    }

    private var gridValue: String? {
        guard let now = model.now else { return nil }
        if let export = now.exportToGrid, export > 1 { return Format.watts(export) }
        return now.gridToHome.map { Format.watts($0) } ?? String(localized: "non mesuré")
    }
}

/// Pli observé et taille de vue correspondante (pour `onGeometryChange`).
private struct FoldSample: Equatable {
    var size: CGSize
    var frame: CGRect?
}

/// État du relevé, lu au texte et au glyphe, jamais à la seule couleur.
struct StatusPill: View {
    let status: NowModel.Status
    let updatedAt: Date?

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.footnote)
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.12), in: Capsule())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var text: String {
        switch status {
        case .notConfigured: return String(localized: "Collecteur non configuré")
        case .loading: return String(localized: "Connexion au collecteur…")
        case .live:
            return updatedAt.map { String(localized: "En direct · \($0.formatted(date: .omitted, time: .standard))") }
                ?? String(localized: "En direct")
        case .stale(let seconds): return String(localized: "Dernière mesure il y a \(seconds / 60) min")
        case .unauthorized: return String(localized: "Jeton refusé par le collecteur")
        case .unreachable(let reason): return String(localized: "Injoignable — \(reason)")
        }
    }

    private var symbol: String {
        switch status {
        case .live: "dot.radiowaves.left.and.right"
        case .loading: "hourglass"
        case .notConfigured: "gearshape"
        case .stale: "clock.badge.exclamationmark"
        case .unauthorized: "lock.trianglebadge.exclamationmark"
        case .unreachable: "wifi.exclamationmark"
        }
    }

    private var color: Color {
        switch status {
        case .live: .green
        case .loading, .notConfigured: .secondary
        case .stale, .unauthorized, .unreachable: .orange
        }
    }
}

/// Niveau de la batterie et sens du flux, le chiffre le plus regardé.
struct BatteryHero: View {
    let now: CollectorNow?

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Palette.battery.opacity(0.2), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: (now?.soc ?? 0) / 100)
                    .stroke(Palette.battery, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(now?.soc.map { "\(Int($0.rounded())) %" } ?? "—")
                    .font(.title2.weight(.semibold).monospacedDigit())
            }
            .frame(width: 104, height: 104)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Batterie")
            .accessibilityValue(now?.soc.map { "\(Int($0.rounded())) %" } ?? "inconnue")

            VStack(alignment: .leading, spacing: 4) {
                Text("Batterie").font(.headline)
                Text(flowText).font(.title3.monospacedDigit()).foregroundStyle(.secondary)
                if let packs = now?.packs, packs > 0 {
                    Text("\(packs) packs").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
    }

    private var flowText: String {
        guard let battery = now?.battery else { return "—" }
        if battery > 5 { return String(localized: "Décharge \(Format.watts(battery))") }
        if battery < -5 { return String(localized: "Charge \(Format.watts(-battery))") }
        return String(localized: "Au repos")
    }
}

struct Tile: View {
    let title: LocalizedStringKey
    let value: String?
    let symbol: String
    let color: Color
    var caption: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.subheadline)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value ?? "—")
                .font(.title2.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let caption {
                Text(caption).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

/// Détail par SolarFlow (écran ouvert seulement).
struct DeviceList: View {
    let now: CollectorNow?

    var body: some View {
        if let devices = now?.devices, devices.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                Text("Appareils").font(.headline)
                ForEach(Array(devices.enumerated()), id: \.offset) { index, device in
                    HStack {
                        Text("SolarFlow \(index + 1)")
                        Spacer()
                        Text(Format.watts(device.solar)).foregroundStyle(Palette.solar)
                        Text(device.soc.map { "\(Int($0.rounded())) %" } ?? "—")
                            .foregroundStyle(Palette.battery)
                            .frame(width: 52, alignment: .trailing)
                    }
                    .font(.subheadline.monospacedDigit())
                }
            }
            .padding()
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
        }
    }
}
