import AppIntents
import ZendureCore

// App Intents (Raccourcis, Siri, Spotlight) — LECTURE SEULE.
// Aucune commande de la batterie (limites, mode AC, réserve…) ne doit jamais
// être exposée ici, ni en widget, ni en raccourci : ces réglages pilotent un
// appareil réel et restent dans l'app, derrière sa confirmation.
//
// Les intents vivent dans la cible app (pas dans ZendureCore ni le widget) :
// ils s'exécutent dans le processus de l'app et lisent le `Monitor` vivant,
// enregistré auprès d'`AppDependencyManager` au lancement.

/// Sections de la fenêtre principale, telles que Raccourcis les propose.
/// Miroir de `MainSection` (le paquet reste sans AppIntents).
enum SectionAppEnum: String, AppEnum {
    case now, energy, projections, history, sun, devices

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Section"

    static let caseDisplayRepresentations: [SectionAppEnum: DisplayRepresentation] = [
        .now: DisplayRepresentation(title: "Maintenant", image: .init(systemName: "gauge.with.needle")),
        .energy: DisplayRepresentation(title: "Mesures", image: .init(systemName: "chart.xyaxis.line")),
        .projections: DisplayRepresentation(title: "Projections", image: .init(systemName: "chart.line.uptrend.xyaxis")),
        .history: DisplayRepresentation(title: "Historique", image: .init(systemName: "calendar")),
        .sun: DisplayRepresentation(title: "Soleil", image: .init(systemName: "sun.horizon.fill")),
        .devices: DisplayRepresentation(title: "Appareils", image: .init(systemName: "battery.100percent.bolt")),
    ]

    /// Exhaustif sur `MainSection` : une section ajoutée oblige à la déclarer ici.
    init(_ section: MainSection) {
        switch section {
        case .now: self = .now
        case .energy: self = .energy
        case .projections: self = .projections
        case .history: self = .history
        case .sun: self = .sun
        case .devices: self = .devices
        }
    }

    var mainSection: MainSection {
        switch self {
        case .now: .now
        case .energy: .energy
        case .projections: .projections
        case .history: .history
        case .sun: .sun
        case .devices: .devices
        }
    }
}

/// Ouvre la fenêtre principale sur une section — même chemin que les liens
/// `zendure-monitor://` et le menu Aller (`MainNavigation`).
struct OpenSectionIntent: AppIntent {
    static let title: LocalizedStringResource = "Ouvrir une section de Zendure Monitor"
    static let description = IntentDescription("Ouvre la fenêtre de Zendure Monitor sur la section choisie.")
    /// L'app passe au premier plan (lancée si besoin) avant `perform`.
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Section", default: .now)
    var section: SectionAppEnum

    static var parameterSummary: some ParameterSummary {
        Summary("Ouvrir \(\.$section)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        MainNavigation.shared.show(section.mainSection)
        return .result()
    }
}

/// Production solaire, batterie, maison et réseau, lus sur le `Monitor` de
/// l'app. Si l'app ne tournait pas, le système la lance en arrière-plan pour
/// exécuter l'intent : la première mesure arrive en quelques secondes, on
/// l'attend brièvement, sinon on répond clairement qu'il n'y a pas encore de
/// données.
struct GetSolarStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "État de l'installation solaire"
    static let description = IntentDescription("Donne la production solaire, la charge de la batterie, la consommation de la maison et l'état du réseau. Lecture seule.")
    /// Pas besoin de fenêtre : la réponse est une phrase (et une valeur texte
    /// réutilisable dans un raccourci).
    static let supportedModes: IntentModes = .background

    /// Attente maximale de la première mesure après un lancement à froid.
    static let firstReadingTimeout: Duration = .seconds(8)

    @Dependency private var monitor: Monitor

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let deadline = ContinuousClock.now.advanced(by: Self.firstReadingTimeout)
        while monitor.state == nil, !monitor.offlineAlert, monitor.lastError == nil,
              ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(250))
        }
        let text = SolarStatusSummary(monitor: monitor).text
        // `text` est déjà localisé : une clé absente du catalogue se rend telle quelle.
        return .result(value: text, dialog: IntentDialog(LocalizedStringResource(stringLiteral: text)))
    }
}

extension SolarStatusSummary {
    /// Lecture instantanée du Monitor : maison = Smart CT + injection quand le
    /// compteur répond, injection SolarFlow seule sinon (comme la scène Soleil).
    @MainActor
    init(monitor: Monitor) {
        if monitor.offlineAlert {
            self = .offline
            return
        }
        guard let state = monitor.state else {
            self = monitor.lastError == nil ? .waiting : .unreachable
            return
        }
        // Même règle que la pastille de la barre de menu : plus d'une minute
        // sans lecture réussie, la mesure n'est plus l'état actuel.
        if ConnectionStatus(monitor: monitor).isStale {
            self = .unreachable
            return
        }
        let ct = monitor.ctReport?.totalPower
        let home = ct.map {
            EnergyMath.homeTotal(ctTotal: $0, gridIn: state.gridInputPower, outputHome: state.outputHomePower)
        } ?? state.outputHomePower
        self = .reading(Reading(solarW: state.solarInputPower,
                                batteryPercent: state.electricLevel,
                                homeW: home,
                                grid: GridState(ctTotal: ct, gridIn: state.gridInputPower)))
    }
}

/// Raccourcis proposés d'office (Spotlight, Siri, app Raccourcis). Chaque
/// phrase doit contenir le nom de l'app ; leurs traductions vivent dans
/// `AppShortcuts.xcstrings`.
struct ZendureShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GetSolarStatusIntent(),
                    phrases: [
                        "État solaire dans \(.applicationName)",
                        "Production solaire dans \(.applicationName)",
                        "Que produisent mes panneaux dans \(.applicationName)",
                    ],
                    shortTitle: "État solaire",
                    systemImageName: "sun.max.fill")
        AppShortcut(intent: OpenSectionIntent(),
                    phrases: [
                        "Ouvrir \(\.$section) dans \(.applicationName)",
                        "Afficher \(\.$section) dans \(.applicationName)",
                        "Ouvrir \(.applicationName)",
                    ],
                    shortTitle: "Ouvrir une section",
                    systemImageName: "macwindow")
    }
}
