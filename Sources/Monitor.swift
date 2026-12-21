import AppKit
import Foundation
import SwiftUI
import UserNotifications
import WidgetKit
import ZendureCore

/// Source des données : API locale du SolarFlow ou cloud Zendure (MQTT).
enum ConnectionMode: String, CaseIterable, Identifiable {
    case local, cloud
    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .local: return "API locale"
        case .cloud: return "Cloud Zendure"
        }
    }
}

/// Solar energy produced on one day (persisted in UserDefaults as `energyWh-<yyyy-MM-dd>`).
struct DayEnergy: Identifiable, Equatable {
    let day: String   // "2026-08-04"
    let date: Date
    let wh: Double
    var id: String { day }
}

@MainActor
final class Monitor: ObservableObject {
    /// Installation entière : agrégat de tous les SolarFlow qui ont répondu
    /// (voir DeviceState.combine) — identique à l'appareil s'il n'y en a qu'un.
    @Published var state: DeviceState?
    /// Détail par appareil, dans l'ordre des réglages (local) ou du deviceList.
    @Published var devices: [DeviceReading] = []
    /// Message quand une partie des appareils seulement a répondu : les
    /// totaux affichés sont alors partiels et doivent être présentés comme tels.
    @Published var partialMessage: String?
    @Published var lastError: String?
    /// True when the last successful poll went through the fallback host.
    @Published var usingFallback = false
    /// Échecs réseau ressemblant à un refus TCC « réseau local » (voir LocalNetworkHint).
    @Published var localNetworkDenied = false
    /// Solar energy produced today (Wh), integrated from the polls while the app runs.
    @Published var energyTodayWh: Double = 0
    /// Last days of production (oldest first, today included), for the history card.
    @Published var dailyEnergy: [DayEnergy] = []
    /// True when the history currently displayed comes from the 24/7 collector.
    @Published var historyFromServer = false
    /// Historiques glissants pour les sparklines (un point par poll réussi).
    @Published var solarHistory: [Double] = []
    @Published var homeHistory: [Double] = []
    @Published var flowHistory: [Double] = []
    private let historyCapacity = 180
    /// Courbe de production du jour : le max de chaque tranche de 5 min (288 max),
    /// persistée par jour (`solarCurve-<day>`) pour survivre aux relances.
    @Published var todayCurve: [Double] = []
    /// Pic de puissance solaire du jour (W), persisté (`peakW-<day>`).
    @Published var peakTodayW: Double = 0
    /// Courbe de consommation maison du jour (même granularité 5 min) pour le
    /// ruban SunRoad — CT + injection quand le Smart CT répond, injection
    /// SolarFlow seule sinon. Persistée (`homeCurve-<day>`/`homePeakW-<day>`).
    @Published var todayHomeCurve: [Double] = []
    @Published var homePeakTodayW: Double = 0
    /// Courbes 5 min du jour (moyennes, trous conservés) pour la vue « Jour »
    /// de l'Historique. Persistées en JSON (`dayCurves-<day>`).
    @Published private(set) var todayCurves: DayCurves
    /// Courbes reçues du collecteur 24/7 (par jour) et jours qu'il connaît :
    /// fusionnées avec les courbes locales pour combler les heures où ce Mac
    /// était éteint.
    @Published private(set) var serverCurves: [String: DayCurves] = [:] {
        didSet { energyRevision += 1 }
    }
    /// Totaux quotidiens du collecteur 24/7 (vue Semaine / Mois / Année).
    @Published private(set) var serverTotals: [String: DayTotals] = [:] {
        didSet { energyRevision += 1 }
    }
    @Published private(set) var serverCurveDays: [String] = [] {
        didSet { energyRevision += 1 }
    }
    /// Part de la production du jour partie charger la batterie (Wh),
    /// persistée (`storedWh-<day>`) — voir EnergyMath.solarToBattery.
    @Published var storedTodayWh: Double = 0
    /// Énergie tirée du réseau aujourd'hui (Wh), persistée (`gridWh-<day>`).
    @Published var gridTodayWh: Double = 0
    /// Incrémenté à chaque changement des données d'énergie (relevé du jour,
    /// collecteur, import dans l'EnergyStore) : les vues Historique s'en
    /// servent comme `task(id:)` pour recharger hors de `body`.
    @Published private(set) var energyRevision = 0

    // MARK: - Cloud mode

    /// Phase courante de la session cloud (pour l'UI des réglages).
    @Published var cloudPhase: CloudService.Phase = .notConfigured
    /// Appareils du compte cloud (deviceList) — tous agrégés.
    @Published var cloudDevices: [ZendureDevice] = []
    /// Dernier état cloud fusionné de chaque appareil (clé = deviceKey).
    var cloudStates: [String: CloudDeviceState] = [:]
    private var cloudService: CloudService?
    /// Au-delà de cet âge, l'instantané cloud est considéré périmé (le poll
    /// getAll tourne à 60 s : 3 cycles manqués = vraie coupure).
    private static let cloudStaleAfter: TimeInterval = 180

    // MARK: - Settings (persisted)

    @Published var connectionMode: ConnectionMode {
        didSet {
            defaults.set(connectionMode.rawValue, forKey: "connectionMode")
            applyConnectionMode()
            scheduleRestart()
        }
    }
    /// Bascule automatique local ⇄ cloud : passe en Cloud après 2 polls locaux
    /// en échec (plus sur le réseau domestique) si une Cloud Key est
    /// enregistrée, et revient en local dès que le SolarFlow répond à une
    /// sonde périodique — voir autoSwitchBackIfLocalReachable().
    @Published var autoSwitchMode: Bool {
        didSet {
            defaults.set(autoSwitchMode, forKey: "autoSwitchMode")
            if !autoSwitchMode { autoSwitchedToCloud = false }
        }
    }
    /// True quand le mode Cloud courant résulte d'une bascule automatique
    /// (le pied de connexion du panneau l'indique).
    @Published var autoSwitchedToCloud = false
    /// Hôtes locaux des SolarFlow de l'installation, interrogés en parallèle.
    /// Le premier garde l'hôte de secours (`fallbackHost`). `deviceHost`
    /// (ancienne clé mono-appareil) reste écrit avec le premier hôte pour
    /// qu'un retour à une version antérieure retrouve son réglage.
    @Published var deviceHosts: [String] {
        didSet {
            defaults.set(deviceHosts, forKey: "deviceHosts")
            defaults.set(deviceHosts.first ?? "", forKey: "deviceHost")
            scheduleRestart()
        }
    }
    /// Hôtes renseignés (vides et espaces écartés).
    var configuredHosts: [String] {
        deviceHosts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    /// Hôte local du compteur Smart CT (optionnel) — mesure le soutirage
    /// réseau réel de la maison. Interrogé quel que soit le mode (le CT n'est
    /// pas relayé par le cloud : API locale uniquement).
    @Published var ctHost: String {
        didSet { defaults.set(ctHost, forKey: "ctHost") }
    }
    /// Dernière mesure du Smart CT — nil dès que le compteur ne répond plus
    /// (le schéma de flux repasse alors en « non mesuré »).
    @Published var ctReport: CTReport?
    /// Un Smart CT est-il configuré (hôte renseigné) ? Permet à l'interface de
    /// distinguer « pas de compteur » de « compteur injoignable » — typiquement
    /// à distance en mode Cloud, le CT n'étant lisible que sur le réseau local.
    var ctConfigured: Bool {
        switch ctSource {
        case .direct:
            return !ctHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .homeAssistant:
            return !homeAssistantURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !homeAssistantCTEntity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && hasHomeAssistantToken
        }
    }
    /// Jeton HA gardé en mémoire : le trousseau n'est lu qu'une fois (à
    /// l'ouverture), pas à chaque rafraîchissement.
    private var homeAssistantToken: String?
    /// Un jeton HA est-il enregistré ? (le jeton lui-même n'est jamais publié)
    @Published private(set) var hasHomeAssistantToken = false
    /// Jeton du collecteur 24/7 (`COLLECTOR_TOKEN`), lu une fois dans le trousseau.
    private var collectorToken: String?
    /// Un jeton de collecteur est-il enregistré ?
    @Published private(set) var hasCollectorToken = false
    /// Le collecteur a refusé le jeton (HTTP 401) : il répond, mais pas à nous.
    @Published private(set) var collectorUnauthorized = false
    /// Source de la mesure Smart CT : le compteur en direct, ou Home Assistant
    /// quand HA l'interroge déjà (le compteur ne sert qu'un client à la fois).
    @Published var ctSource: SmartCTSource {
        didSet { defaults.set(ctSource.rawValue, forKey: "ctSource") }
    }
    /// URL de Home Assistant (ex. `http://192.168.1.10:8123`).
    @Published var homeAssistantURL: String {
        didSet { defaults.set(homeAssistantURL, forKey: "homeAssistantURL") }
    }
    /// Entité HA qui relaie le `total_power` du Smart CT (W, positif en soutirage).
    @Published var homeAssistantCTEntity: String {
        didSet { defaults.set(homeAssistantCTEntity, forKey: "homeAssistantCTEntity") }
    }
    /// Libellé de la source pour l'interface (hôte du CT ou entité HA).
    var ctSourceLabel: String {
        switch ctSource {
        case .direct: return ctHost
        case .homeAssistant: return "Home Assistant · \(homeAssistantCTEntity)"
        }
    }
    /// Optional second host tried when the primary is unreachable (e.g. a
    /// Tailscale/VPN address for remote access).
    @Published var fallbackHost: String {
        didSet { defaults.set(fallbackHost, forKey: "fallbackHost") }
    }
    /// Optional 24/7 collector base host:port (Scripts/collector) — when set and
    /// reachable, the daily history and today's energy come from it instead of
    /// the local (Mac-uptime-bound) accumulation.
    @Published var historyServer: String {
        didSet {
            defaults.set(historyServer, forKey: "historyServer")
            lastServerFetch = .distantPast
            // Les mesures de l'ancien collecteur ne doivent pas rester affichées.
            if historyServer != oldValue {
                pushedSettings = nil
                settingsRetry = nil
                settingsEpoch += 1
                serverCurves = [:]
                serverTotals = [:]
                serverCurveDays = []
            }
        }
    }
    @Published var pollInterval: Double {
        didSet { defaults.set(pollInterval, forKey: "pollInterval"); scheduleRestart() }
    }
    @Published var showSolarInBar: Bool {
        didSet { defaults.set(showSolarInBar, forKey: "showSolarInBar") }
    }
    @Published var showBatteryInBar: Bool {
        didSet { defaults.set(showBatteryInBar, forKey: "showBatteryInBar") }
    }
    @Published var showHomeInBar: Bool {
        didSet { defaults.set(showHomeInBar, forKey: "showHomeInBar") }
    }
    @Published var lowSocAlertEnabled: Bool {
        didSet {
            defaults.set(lowSocAlertEnabled, forKey: "lowSocAlertEnabled")
            if lowSocAlertEnabled { notifier.requestAuthorization() }
            refreshNotificationsStatus()
        }
    }
    /// Alerte batterie activée mais notifications refusées par macOS.
    @Published var notificationsDenied = false
    @Published var lowSocThreshold: Double {
        didSet { defaults.set(lowSocThreshold, forKey: "lowSocThreshold") }
    }
    /// Prix du kWh (€) et facteur d'émission (g CO₂/kWh) pour les estimations.
    @Published var kwhPrice: Double {
        didSet { defaults.set(kwhPrice, forKey: "kwhPrice") }
    }
    /// Heures creuses : désactivées par défaut, `kwhPrice` reste alors le
    /// prix unique. Activées, `kwhPrice` devient le prix des heures pleines.
    @Published var offPeakEnabled: Bool {
        didSet {
            defaults.set(offPeakEnabled, forKey: "offPeakEnabled")
            // Première activation : le prix creux part du prix du kWh du
            // moment (et non de celui lu au lancement), et il est gardé.
            if offPeakEnabled, defaults.object(forKey: "offPeakKwhPrice") == nil {
                offPeakPrice = kwhPrice
            }
        }
    }
    @Published var offPeakPrice: Double {
        didSet { defaults.set(offPeakPrice, forKey: "offPeakKwhPrice") }
    }
    /// Une ou deux plages, en minutes depuis minuit.
    @Published var offPeakRanges: [Tariff.TimeRange] {
        didSet {
            defaults.set(offPeakRanges.flatMap { [$0.startMinute, $0.endMinute] }, forKey: "offPeakRanges")
        }
    }
    /// Tarif en vigueur, dérivé à chaque lecture des réglages ci-dessus.
    var tariff: Tariff {
        offPeakEnabled
            ? Tariff(peakPrice: kwhPrice, offPeakPrice: offPeakPrice, offPeakRanges: offPeakRanges)
            : .single(kwhPrice)
    }
    /// Plage creuse proposée par défaut (la plus courante en France).
    static let defaultOffPeakRange = Tariff.TimeRange(start: (22, 0), end: (6, 0))

    /// Plages enregistrées (`[début, fin, début, fin]` en minutes) : une paire
    /// incomplète est ignorée, au plus deux plages ; rien d'exploitable donne
    /// la plage par défaut.
    static func offPeakRanges(from defaults: UserDefaults) -> [Tariff.TimeRange] {
        let stored = (defaults.array(forKey: "offPeakRanges") as? [Int]) ?? []
        let pairs = stride(from: 0, to: stored.count - 1, by: 2).map {
            Tariff.TimeRange(startMinute: stored[$0], endMinute: stored[$0 + 1])
        }
        return pairs.isEmpty ? [defaultOffPeakRange] : Array(pairs.prefix(2))
    }
    @Published var co2Factor: Double {
        didSet { defaults.set(co2Factor, forKey: "co2Factor") }
    }
    /// Notifications optionnelles (opt-in).
    @Published var notifyFullBattery: Bool {
        didSet {
            defaults.set(notifyFullBattery, forKey: "notifyFullBattery")
            if notifyFullBattery { notifier.requestAuthorization() }
            refreshNotificationsStatus()
        }
    }
    @Published var notifyGridDraw: Bool {
        didSet {
            defaults.set(notifyGridDraw, forKey: "notifyGridDraw")
            if notifyGridDraw { notifier.requestAuthorization() }
            refreshNotificationsStatus()
        }
    }
    @Published var notifyDailyRecord: Bool {
        didSet {
            defaults.set(notifyDailyRecord, forKey: "notifyDailyRecord")
            if notifyDailyRecord { notifier.requestAuthorization() }
            refreshNotificationsStatus()
        }
    }
    /// Alertes de panne (activées par défaut — incident du 2026-08-07 : le
    /// SolarFlow est tombé en défaut puis hors réseau sans que l'app ne dise rien).
    @Published var notifyUnreachable: Bool {
        didSet {
            defaults.set(notifyUnreachable, forKey: "notifyUnreachable")
            if notifyUnreachable { notifier.requestAuthorization() }
            refreshNotificationsStatus()
        }
    }
    /// Minutes de silence réseau tolérées avant l'alerte « injoignable ».
    @Published var unreachableMinutes: Double {
        didSet {
            defaults.set(unreachableMinutes, forKey: "unreachableMinutes")
            watchdog.unreachableAfter = unreachableMinutes * 60
        }
    }
    @Published var notifyNoProduction: Bool {
        didSet {
            defaults.set(notifyNoProduction, forKey: "notifyNoProduction")
            if notifyNoProduction { notifier.requestAuthorization() }
            refreshNotificationsStatus()
        }
    }
    /// Vrai quand l'appareil est injoignable au-delà du seuil — la barre de
    /// menu passe en ⚠️ (voir MenuBarLabel).
    @Published var offlineAlert = false

    private var pollTask: Task<Void, Never>?
    private var restartDebounce: Task<Void, Never>?
    /// Dernier essai de l'hôte principal quand on est passé sur le secours.
    private var lastPrimaryAttempt: Date = .distantPast
    /// Échecs locaux consécutifs (hôte principal ET secours) — la bascule
    /// automatique vers le cloud se déclenche au deuxième.
    private var localFailureStreak = 0
    /// Dernière sonde de l'hôte local en mode Cloud (bascule auto retour).
    private var lastLocalProbe: Date = .distantPast
    private let defaults: UserDefaults
    private let transport: HTTPTransport
    private let now: () -> Date
    /// Attente injectable (délai de réveil) : les tests l'enregistrent au
    /// lieu de dormir.
    private let sleep: (Duration) async -> Void
    private let notifier: Notifier
    private let widgets: WidgetReloader
    private let credentials: CredentialStore
    /// Historique local sur fichiers (2 ans) — voir EnergyStore. Les clés
    /// UserDefaults restent écrites en parallèle (retour à une version
    /// antérieure).
    private let energyStore: EnergyStore
    /// Travaux EnergyStore enchaînés dans l'ordre d'émission.
    private var energyStoreWork: Task<Void, Never>?
    /// Faux en tests : ni boucle de poll, ni observateur de réveil, ni
    /// session cloud, ni demande d'autorisation au lancement.
    private let startLoops: Bool
    /// Logique pure des cumuls du jour (Wh, courbe, pic) — voir DailyAccumulator.
    private var accumulator: DailyAccumulator
    private var energyDay: String
    /// Alertes batterie faible / pleine, suivies appareil par appareil.
    private var batteryAlerts = BatteryAlerts()
    private var lastWidgetReload: Date = .distantPast
    private var lastServerFetch: Date = .distantPast
    /// Réglages d'installation déjà envoyés au collecteur, et quand.
    private var pushedSettings: (settings: InstallationSettings, at: Date)?
    /// Après un échec, le même contenu n'est pas renvoyé avant cette date.
    private var settingsRetry: (settings: InstallationSettings, after: Date)?
    private var isPushingSettings = false
    /// Réglages arrivés pendant un envoi : envoyés juste après.
    private var queuedSettings: InstallationSettings?
    /// Change avec le collecteur ou son jeton : un envoi parti avant ne compte plus.
    private var settingsEpoch = 0
    private var lastCurveSave: Date = .distantPast
    private var lastGridDrawNotify: Date = .distantPast
    private var recordNotifiedDay = ""
    /// Détection de panne de l'installation entière (aucun appareil ne répond).
    private var watchdog = OutageWatchdog()
    /// Détection par appareil (clé = DeviceReading.id) : un SolarFlow muet ou
    /// à l'arrêt en plein jour se noierait dans la somme des autres.
    private var deviceWatchdogs: [String: OutageWatchdog] = [:]

    init(defaults: UserDefaults = .standard,
         transport: HTTPTransport = URLSessionTransport(),
         now: @escaping () -> Date = { Date() },
         sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         notifier: Notifier = SystemNotifier(),
         widgets: WidgetReloader = SystemWidgetReloader(),
         credentials: CredentialStore = KeychainCredentialStore(),
         energyStore: EnergyStore? = nil,
         startLoops: Bool = true) {
        self.defaults = defaults
        self.transport = transport
        self.now = now
        self.sleep = sleep
        self.notifier = notifier
        self.widgets = widgets
        self.credentials = credentials
        self.startLoops = startLoops
        // Sans boucles (tests), jamais le vrai Application Support : sans
        // magasin fourni, un magasin désactivé (aucune E/S, rien à nettoyer).
        self.energyStore = energyStore ?? (startLoops
            ? EnergyStore.applicationSupport()
            : EnergyStore(root: nil))

        connectionMode = ConnectionMode(rawValue: defaults.string(forKey: "connectionMode") ?? "local") ?? .local
        autoSwitchMode = defaults.bool(forKey: "autoSwitchMode")
        // Migration mono → multi-appareils, matérialisée dans le stockage dès
        // l'ouverture (une migration recalculée à chaque lecture a déjà coûté
        // des réglages perdus — voir PanelArrayStore).
        var hosts = defaults.stringArray(forKey: "deviceHosts") ?? []
        if hosts.isEmpty, let legacy = defaults.string(forKey: "deviceHost"),
           !legacy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            hosts = [legacy]
            defaults.set(hosts, forKey: "deviceHosts")
        }
        deviceHosts = hosts
        ctHost = defaults.string(forKey: "ctHost") ?? ""
        ctSource = defaults.string(forKey: "ctSource").flatMap(SmartCTSource.init(rawValue:)) ?? .direct
        homeAssistantURL = defaults.string(forKey: "homeAssistantURL") ?? ""
        homeAssistantCTEntity = defaults.string(forKey: "homeAssistantCTEntity") ?? HomeAssistantCT.defaultEntity
        homeAssistantToken = credentials.read(account: KeychainHelper.homeAssistantTokenAccount)
        hasHomeAssistantToken = homeAssistantToken != nil
        collectorToken = credentials.read(account: KeychainHelper.collectorTokenAccount)
        hasCollectorToken = collectorToken != nil
        fallbackHost = defaults.string(forKey: "fallbackHost") ?? ""
        historyServer = defaults.string(forKey: "historyServer") ?? ""
        let saved = defaults.double(forKey: "pollInterval")
        pollInterval = saved >= 2 ? saved : 5
        showSolarInBar = defaults.object(forKey: "showSolarInBar") as? Bool ?? true
        showBatteryInBar = defaults.object(forKey: "showBatteryInBar") as? Bool ?? false
        showHomeInBar = defaults.object(forKey: "showHomeInBar") as? Bool ?? false
        lowSocAlertEnabled = defaults.object(forKey: "lowSocAlertEnabled") as? Bool ?? true
        let threshold = defaults.double(forKey: "lowSocThreshold")
        lowSocThreshold = threshold > 0 ? threshold : 15

        // Thème : l'app suit l'apparence du système (décision O5). L'ancienne
        // clé `appearanceMode` n'est plus lue ; elle reste, inoffensive.

        let price = defaults.object(forKey: "kwhPrice") as? Double ?? 0.20
        kwhPrice = price
        offPeakEnabled = defaults.bool(forKey: "offPeakEnabled")
        offPeakPrice = defaults.object(forKey: "offPeakKwhPrice") as? Double ?? price
        offPeakRanges = Self.offPeakRanges(from: defaults)
        co2Factor = defaults.object(forKey: "co2Factor") as? Double ?? 55
        notifyFullBattery = defaults.bool(forKey: "notifyFullBattery")
        notifyGridDraw = defaults.bool(forKey: "notifyGridDraw")
        notifyDailyRecord = defaults.bool(forKey: "notifyDailyRecord")
        notifyUnreachable = defaults.object(forKey: "notifyUnreachable") as? Bool ?? true
        let minutes = defaults.double(forKey: "unreachableMinutes")
        unreachableMinutes = minutes >= 5 ? minutes : 10
        notifyNoProduction = defaults.object(forKey: "notifyNoProduction") as? Bool ?? true

        energyDay = Self.dayKey(now())
        accumulator = DailyAccumulator(
            day: energyDay,
            solarWh: defaults.double(forKey: "energyWh-\(energyDay)"),
            storedWh: defaults.double(forKey: "storedWh-\(energyDay)"),
            gridWh: defaults.double(forKey: "gridWh-\(energyDay)"),
            curve: defaults.array(forKey: "solarCurve-\(energyDay)") as? [Double] ?? [],
            peakW: defaults.double(forKey: "peakW-\(energyDay)"),
            homeCurve: defaults.array(forKey: "homeCurve-\(energyDay)") as? [Double] ?? [],
            homePeakW: defaults.double(forKey: "homePeakW-\(energyDay)")
        )
        todayCurves = Self.legacyDayCurves(energyDay, from: defaults) ?? DayCurves(day: energyDay)
        energyTodayWh = accumulator.solarWh
        todayCurve = accumulator.curve
        peakTodayW = accumulator.peakW
        todayHomeCurve = accumulator.homeCurve
        homePeakTodayW = accumulator.homePeakW
        storedTodayWh = accumulator.storedWh
        gridTodayWh = accumulator.gridWh
        // Clés héritées lues AVANT toute purge UserDefaults (15/90 jours).
        importLegacyEnergy(EnergyStore.LegacySnapshot(defaults: defaults))
        pruneAuxKeys()

        watchdog = OutageWatchdog(startedAt: now())
        watchdog.unreachableAfter = unreachableMinutes * 60
        if startLoops, anyAlertEnabled { notifier.requestAuthorization() }
        reloadDailyEnergy()
        applyConnectionMode()
        restart()
        refreshNotificationsStatus()

        guard startLoops else { return }

        // Réveil de veille : le socket MQTT est mort (parfois silencieusement)
        // et le Wi-Fi met quelques secondes à remonter — relancer la session
        // cloud et le poll sans attendre le timeout du keepalive.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleWake() }
        }
    }

    /// Petit délai pour laisser le Wi-Fi se rattacher, puis redémarrage franc
    /// de la session cloud (si mode Cloud) et du cycle de poll. Si le réseau
    /// n'est toujours pas prêt, CloudService ré-essaie désormais tout seul
    /// toutes les 15 s.
    private func handleWake() {
        Task { @MainActor [weak self] in
            await self?.resumeAfterWake()
        }
    }

    func resumeAfterWake() async {
        await sleep(.seconds(3))
        if connectionMode == .cloud {
            startCloudService()
        }
        scheduleRestart()
    }

    /// Au moins une alerte activée : sans autorisation, elle ne s'afficherait pas.
    var anyAlertEnabled: Bool {
        lowSocAlertEnabled || notifyFullBattery || notifyGridDraw || notifyDailyRecord
            || notifyUnreachable || notifyNoProduction
    }

    /// Vérification au démarrage (et au changement d'un réglage d'alerte) pour
    /// signaler en amont une autorisation manquante plutôt que d'échouer en
    /// silence au moment d'envoyer la notification.
    func refreshNotificationsStatus() {
        guard anyAlertEnabled else {
            notificationsDenied = false
            return
        }
        notifier.fetchAuthorizationDenied { [weak self] denied in
            MainActor.assumeIsolated { self?.notificationsDenied = denied }
        }
    }

    func restart() {
        lastPrimaryAttempt = .distantPast
        guard startLoops else { return }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.refresh()
                try? await Task.sleep(for: .seconds(self.pollInterval))
            }
        }
    }

    /// Le champ hôte et le slider d'intervalle déclenchent leur didSet à
    /// chaque frappe/cran : attendre que la saisie se pose avant de relancer
    /// le polling (sinon on interroge des adresses partielles).
    private func scheduleRestart() {
        guard startLoops else { return }
        restartDebounce?.cancel()
        restartDebounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            self?.restart()
        }
    }

    func refresh() async {
        if connectionMode == .cloud { await autoSwitchBackIfLocalReachable() }
        do {
            let readings = connectionMode == .cloud ? try cloudReadings() : try await localReadings()
            devices = readings
            let answered = readings.compactMap(\.state)
            checkDeviceOutages(readings, partial: !answered.isEmpty)
            guard let fresh = DeviceState.combine(answered) else {
                throw readings.lazy.compactMap(\.error).first ?? ZendureError.noHost
            }
            let missing = readings.count - answered.count
            partialMessage = missing == 0 ? nil
                : String(localized: "\(missing) appareil(s) sur \(readings.count) sans réponse — totaux partiels.")
            state = fresh
            usingFallback = connectionMode == .local && readings.first.map { reading in
                reading.state != nil && reading.host != reading.id
            } == true
            lastError = nil
            localNetworkDenied = false
            localFailureStreak = 0
            append(fresh.solarInputPower, to: &solarHistory)
            append(fresh.outputHomePower, to: &homeHistory)
            append(fresh.batteryFlow, to: &flowHistory)
            accumulateEnergy(fresh)
            checkBatteryAlerts(readings)
            checkExtraNotifications(fresh)
            // Le watchdog global ne suit que « l'installation répond-elle ? » :
            // l'anomalie de production est jugée par appareil (élévation
            // négative = détection désactivée ici).
            _ = watchdog.deviceResponded(solarW: fresh.solarInputPower, homeW: fresh.outputHomePower,
                                         elevation: -90, at: now())
            offlineAlert = false
            publishWidgetSnapshot(fresh)
            await refreshSmartCT()
            await refreshHistoryFromServer()
        } catch {
            // Garder les dernières valeurs affichées (grisées côté panneau,
            // voir MenuView.isStale) plutôt que de retomber sur « Pas de
            // données » : en coupure réseau, l'état d'avant reste utile.
            lastError = error.localizedDescription
            partialMessage = nil
            accumulator.resetSampleClock()
            todayCurves.resetSampleClock()
            localNetworkDenied = connectionMode == .local && Self.looksLikeLocalNetworkDenial(error)
            if connectionMode == .local {
                localFailureStreak += 1
                // Bascule automatique : après 2 échecs consécutifs (hôte
                // principal et secours compris), passer en Cloud si une
                // Cloud Key est enregistrée — typiquement quand le Mac a
                // quitté le réseau domestique.
                if autoSwitchMode, localFailureStreak >= 2, loadCloudKey() != nil {
                    localFailureStreak = 0
                    lastLocalProbe = now()
                    autoSwitchedToCloud = true
                    connectionMode = .cloud
                }
            }
            // Le Smart CT est un appareil distinct : sa mesure reste suivie
            // (ou invalidée) même quand le SolarFlow ne répond pas.
            await refreshSmartCT()
            if let event = watchdog.pollFailed(at: now()), notifyUnreachable,
               case .unreachable(let since) = event {
                let minutes = Int(now().timeIntervalSince(since) / 60)
                notify(id: "unreachable",
                       title: String(localized: "SolarFlow injoignable"),
                       body: String(localized: "Aucune réponse de l'appareil depuis \(minutes) min — vérifier la batterie et son réseau."))
            }
            offlineAlert = watchdog.isOffline(at: now())
        }
    }

    // MARK: - Alertes de panne

    /// Élévation solaire actuelle si la position est configurée (Réglages → Installation),
    /// sinon -90 (détection d'anomalie désactivée).
    private var currentSunElevation: Double {
        let latitude = defaults.double(forKey: "sunLatitude")
        let longitude = defaults.double(forKey: "sunLongitude")
        guard latitude != 0 || longitude != 0 else { return -90 }
        return SunCalc.compute(at: now(), latitude: latitude, longitude: longitude).elevation
    }

    /// Pannes par appareil : production nulle en plein jour pour chaque
    /// SolarFlow qui répond, et — quand les autres répondent (`partial`) —
    /// un appareil muet. La coupure totale reste signalée par le watchdog
    /// global (notification « SolarFlow injoignable » du chemin d'erreur).
    private func checkDeviceOutages(_ readings: [DeviceReading], partial: Bool) {
        let elevation = currentSunElevation
        let several = readings.count > 1
        deviceWatchdogs = deviceWatchdogs.filter { key, _ in readings.contains { $0.id == key } }
        for reading in readings {
            var dog = deviceWatchdogs[reading.id] ?? OutageWatchdog(unreachableAfter: unreachableMinutes * 60, startedAt: now())
            dog.unreachableAfter = unreachableMinutes * 60
            if let state = reading.state {
                let event = dog.deviceResponded(solarW: state.solarInputPower,
                                                homeW: state.outputHomePower,
                                                elevation: elevation, at: now())
                if let event, notifyNoProduction, case .productionAnomaly(let since) = event {
                    let minutes = Int(now().timeIntervalSince(since) / 60)
                    let subject = several ? reading.name : String(localized: "Le SolarFlow")
                    notify(id: "production-anomaly-\(reading.id)",
                           title: String(localized: "Production solaire anormale"),
                           body: String(localized: "\(subject) ne produit ni n'injecte rien depuis \(minutes) min alors que le soleil est haut — vérifier l'appareil (défaut, batterie pleine sans exutoire…)."))
                }
            } else if let event = dog.pollFailed(at: now()), partial, notifyUnreachable,
                      case .unreachable(let since) = event {
                let minutes = Int(now().timeIntervalSince(since) / 60)
                notify(id: "unreachable-\(reading.id)",
                       title: String(localized: "Un SolarFlow ne répond plus"),
                       body: String(localized: "\(reading.name) ne répond plus depuis \(minutes) min — les totaux affichés n'incluent plus cet appareil."))
            }
            deviceWatchdogs[reading.id] = dog
        }
    }

    /// TN3179 : un refus TCC « réseau local » remonte en ENETDOWN (POSIX 50)
    /// ou NSURLErrorNotConnectedToInternet. EHOSTUNREACH (65), -1004 et -1003
    /// sont ambigus (device éteint, mDNS bloqué…) mais méritent le même
    /// guidage — le bandeau reste formulé au conditionnel.
    static func looksLikeLocalNetworkDenial(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        while let nsError = current {
            if nsError.domain == NSPOSIXErrorDomain, nsError.code == 50 || nsError.code == 65 {
                return true
            }
            if nsError.domain == NSURLErrorDomain,
               [NSURLErrorNotConnectedToInternet,
                NSURLErrorCannotConnectToHost,
                NSURLErrorCannotFindHost].contains(nsError.code) {
                return true
            }
            current = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// One-shot probe used by the settings window ("Tester la connexion").
    func test(host: String) async -> Result<DeviceState, Error> {
        do { return .success(try await fetchReport(host: host)) }
        catch { return .failure(error) }
    }

    // MARK: - Cloud

    /// Applique le mode de connexion : démarre la session cloud ou l'arrête
    /// (retour au mode local).
    private func applyConnectionMode() {
        if connectionMode == .cloud {
            startCloudService()
        } else {
            cloudService?.stop()
            cloudService = nil
            cloudStates = [:]
            cloudPhase = .notConfigured
        }
    }

    /// Démarre (ou redémarre) la session cloud avec le jeton du trousseau.
    private func startCloudService() {
        guard startLoops else { return }
        let service: CloudService
        if let existing = cloudService {
            service = existing
        } else {
            service = CloudService()
            // Les callbacks sont dispatchés sur le main thread par CloudService.
            service.onPhaseChanged = { [weak self] phase in
                MainActor.assumeIsolated { self?.cloudPhase = phase }
            }
            service.onDevicesChanged = { [weak self] devices in
                MainActor.assumeIsolated { self?.cloudDevices = devices }
            }
            service.onStateChanged = { [weak self] deviceKey, state in
                MainActor.assumeIsolated {
                    self?.cloudStates[deviceKey] = state
                }
            }
            cloudService = service
        }
        guard let token = credentials.read(account: KeychainHelper.cloudKeyAccount),
              !token.isEmpty else {
            cloudPhase = .notConfigured
            return
        }
        service.start(cloudKeyToken: token)
    }

    /// Lecture de chaque appareil du compte depuis le flux MQTT — jette si la
    /// session cloud est en erreur ou sans appareil, pour que la chaîne
    /// d'erreur existante (lastError, watchdog, isStale) s'applique à
    /// l'identique ; un appareil sans données ou périmé porte son erreur.
    func cloudReadings() throws -> [DeviceReading] {
        if case .failed(let message) = cloudPhase {
            throw ZendureError.cloudUnavailable(message)
        }
        if cloudPhase == .notConfigured {
            throw ZendureError.noCloudKey
        }
        guard !cloudDevices.isEmpty else { throw ZendureError.cloudWaiting }
        return cloudDevices.map { device in
            var reading = DeviceReading(id: device.deviceKey, name: device.displayName)
            if let latest = cloudStates[device.deviceKey], let date = latest.lastUpdate {
                if now().timeIntervalSince(date) < Self.cloudStaleAfter {
                    reading.state = latest.deviceState(fallbackSerial: device.snNumber)
                } else {
                    reading.error = ZendureError.cloudStale
                }
            } else {
                reading.error = ZendureError.cloudWaiting
            }
            return reading
        }
    }

    /// Enregistre (ou efface, si vide) le Cloud Key dans le trousseau et
    /// relance la session cloud si le mode Cloud est actif.
    func saveCloudKey(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            credentials.delete(account: KeychainHelper.cloudKeyAccount)
            cloudService?.stop()
            cloudStates = [:]
            cloudPhase = .notConfigured
        } else {
            credentials.save(trimmed, account: KeychainHelper.cloudKeyAccount)
            if connectionMode == .cloud { startCloudService() }
        }
    }

    func loadCloudKey() -> String? {
        credentials.read(account: KeychainHelper.cloudKeyAccount)
    }

    /// Sonde one-shot des réglages : décode le jeton et appelle deviceList.
    func testCloudKey(_ token: String) async -> Result<[ZendureDevice], Error> {
        do {
            let key = try CloudKey.decode(token)
            let (devices, _) = try await ZendureAPI.fetchDeviceList(cloudKey: key)
            return .success(devices)
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Fetching

    /// Bascule auto retour : en mode Cloud avec l'option active, sonde les
    /// hôtes locaux toutes les 60 s (timeout 5 s, hors du réseau domestique la
    /// sonde échoue vite) et repasse en local dès qu'un SolarFlow répond.
    private func autoSwitchBackIfLocalReachable() async {
        guard autoSwitchMode, connectionMode == .cloud else { return }
        let targets = configuredHosts
        guard !targets.isEmpty,
              now().timeIntervalSince(lastLocalProbe) >= 60 else { return }
        lastLocalProbe = now()
        let reachable = await withTaskGroup(of: Bool.self) { group in
            for target in targets {
                group.addTask { [weak self] in (try? await self?.fetchReport(host: target)) != nil }
            }
            for await ok in group where ok { group.cancelAll(); return true }
            return false
        }
        if reachable {
            localFailureStreak = 0
            autoSwitchedToCloud = false
            connectionMode = .local
        }
    }

    /// Interroge tous les SolarFlow en parallèle — en séquentiel, un appareil
    /// éteint ajouterait son timeout (5 s) à chaque poll. Ne jette que s'il
    /// n'y a aucun hôte ; chaque échec reste porté par sa lecture.
    private func localReadings() async throws -> [DeviceReading] {
        let hosts = configuredHosts
        guard !hosts.isEmpty else { throw ZendureError.noHost }
        let results = await withTaskGroup(of: (Int, DeviceReading).self) { group in
            for (index, host) in hosts.enumerated() {
                group.addTask { [weak self] in
                    var reading = DeviceReading(id: host, name: host)
                    guard let self else { return (index, reading) }
                    do {
                        // L'hôte de secours (VPN, relais) est rattaché au
                        // premier appareil, celui de l'installation d'origine.
                        let (state, answered) = index == 0
                            ? try await self.fetchWithFallback(primary: host)
                            : (try await self.fetchReport(host: host), host)
                        reading.state = state
                        reading.host = answered
                        if let sn = state.serialNumber { reading.name = sn }
                    } catch {
                        reading.error = error
                    }
                    return (index, reading)
                }
            }
            var collected: [(Int, DeviceReading)] = []
            for await result in group { collected.append(result) }
            return collected
        }
        return results.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// Hôte principal avec repli sur `fallbackHost` ; renvoie l'hôte qui a
    /// effectivement répondu (cible des commandes).
    private func fetchWithFallback(primary host: String) async throws -> (DeviceState, answeredBy: String) {
        let fallback = fallbackHost.trimmingCharacters(in: .whitespacesAndNewlines)
        // Une fois passé sur l'hôte de secours, rester dessus : réessayer le
        // principal à chaque poll coûterait son timeout (5 s) à chaque
        // rafraîchissement. On ne le reteste que toutes les 2 min.
        if usingFallback, !fallback.isEmpty,
           now().timeIntervalSince(lastPrimaryAttempt) < 120 {
            if let state = try? await fetchReport(host: fallback) {
                return (state, fallback)
            }
            // Le secours ne répond plus : retomber sur l'essai complet.
        }
        lastPrimaryAttempt = now()
        do {
            return (try await fetchReport(host: host), host)
        } catch {
            guard !fallback.isEmpty else { throw error }
            return (try await fetchReport(host: fallback), fallback)
        }
    }

    // MARK: - Control (POST /properties/write)

    /// Sends a control command to ONE device. ⚠️ This drives the real battery.
    /// La cible est une lecture d'appareil (SN + hôte qui a répondu), jamais
    /// l'agrégat : avec plusieurs SolarFlow, un SN envoyé au mauvais hôte
    /// piloterait une batterie à l'aveugle.
    /// Mode Cloud : lecture seule — `properties/write` via MQTT n'a jamais été
    /// validé en réel, on refuse plutôt que de piloter la batterie à l'aveugle.
    func writeProperties(_ properties: [String: Any], to deviceID: DeviceReading.ID) async throws {
        guard connectionMode == .local else { throw ZendureError.cloudReadOnly }
        guard let device = devices.first(where: { $0.id == deviceID }),
              let sn = device.state?.serialNumber, let host = device.host else { throw ZendureError.noHost }
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, let url = URL(string: "http://\(target)/properties/write") else {
            throw ZendureError.noHost
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["sn": sn, "properties": properties])
        let (_, response) = try await transport.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ZendureError.badResponse(http.statusCode)
        }
        await refresh()
    }

    // MARK: - Widget

    private func publishWidgetSnapshot(_ state: DeviceState) {
        widgets.writeSnapshot(WidgetSnapshot(
            capturedAt: state.updatedAt,
            solarInputPower: state.solarInputPower,
            electricLevel: state.electricLevel,
            outputHomePower: state.outputHomePower,
            batteryFlow: state.batteryFlow,
            energyTodayWh: energyTodayWh,
            solarHistory: Array(solarHistory.suffix(24)),
            dailyEnergy: dailyEnergy.map { WidgetSnapshot.DayWh(day: $0.day, wh: $0.wh) },
            todaySolarHourly: mergedTodayCurves.solar.hourlyMeans,
            todayHomeHourly: mergedTodayCurves.home.hourlyMeans,
            kwhPrice: kwhPrice,
            co2GramsPerKWh: co2Factor
        ))
        // Widgets refresh on their own timeline; a reload every 2 min keeps
        // them reasonably fresh without hammering WidgetKit's budget.
        if now().timeIntervalSince(lastWidgetReload) >= 120 {
            lastWidgetReload = now()
            widgets.reloadAllTimelines()
        }
    }

    // MARK: - CSV export

    /// CSV of every stored day (up to 90), oldest first: `date,wh`.
    func historyCSV() -> String {
        EnergyCSV.daily(collectDailyEnergy().map { ($0.day, $0.wh) })
    }

    private func fetchReport(host: String) async throws -> DeviceState {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: "http://\(trimmed)/properties/report") else {
            throw ZendureError.noHost
        }
        let (data, response) = try await transport.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ZendureError.badResponse(http.statusCode)
        }
        return try ZendureParser.parse(data, now: now())
    }

    // MARK: - Smart CT

    /// Interroge le Smart CT (best effort), en direct ou via Home Assistant
    /// selon `ctSource` : succès → mesure fraîche, échec → nil, pour que
    /// l'interface ne présente jamais une mesure figée comme un flux réel.
    private func refreshSmartCT() async {
        guard ctConfigured else {
            ctReport = nil
            return
        }
        let source = ctSource, host = ctHost, url = homeAssistantURL, entity = homeAssistantCTEntity
        let result = await fetchSmartCT(source: source, host: host, haURL: url, haEntity: entity,
                                        haToken: homeAssistantToken)
        // Réglages changés pendant la requête : la réponse décrit l'ancienne source.
        guard source == ctSource, host == ctHost, url == homeAssistantURL, entity == homeAssistantCTEntity else {
            ctReport = nil
            return
        }
        switch result {
        case .success(let report): ctReport = report
        case .failure: ctReport = nil
        }
    }

    /// Sonde one-shot des réglages (« Tester ») pour le Smart CT en direct.
    func testSmartCT(host: String) async -> Result<CTReport, Error> {
        await fetchSmartCT(source: .direct, host: host, haURL: "", haEntity: "", haToken: nil)
    }

    /// Sonde one-shot des réglages pour le Smart CT lu via Home Assistant.
    /// `token` : jeton saisi mais pas encore enregistré ; à défaut, celui du trousseau.
    func testSmartCTViaHomeAssistant(url: String, entity: String, token: String? = nil) async -> Result<CTReport, Error> {
        let typed = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = (typed?.isEmpty == false) ? typed : homeAssistantToken
        return await fetchSmartCT(source: .homeAssistant, host: "", haURL: url, haEntity: entity, haToken: effective)
    }

    private func fetchSmartCT(source: SmartCTSource, host: String, haURL: String,
                              haEntity: String, haToken: String?) async -> Result<CTReport, Error> {
        do {
            switch source {
            case .direct:
                let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, let url = URL(string: "http://\(trimmed)/properties/report") else {
                    throw ZendureError.noHost
                }
                let (data, response) = try await transport.data(from: url)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    throw ZendureError.badResponse(http.statusCode)
                }
                return .success(try SmartCTParser.parse(data, at: now()))
            case .homeAssistant:
                guard HomeAssistantCT.normalizedBaseURL(haURL) != nil else { throw ZendureError.invalidHomeAssistantURL }
                guard HomeAssistantCT.normalizedEntity(haEntity) != nil else { throw ZendureError.invalidHomeAssistantEntity }
                guard let token = haToken, !token.isEmpty else { throw ZendureError.noHomeAssistantToken }
                guard let request = HomeAssistantCT.request(baseURL: haURL, entity: haEntity, token: token) else {
                    throw ZendureError.invalidHomeAssistantURL
                }
                let (data, response) = try await transport.dataWithoutRedirects(for: request)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    switch http.statusCode {
                    case 401: throw ZendureError.homeAssistantUnauthorized
                    case 300..<400: throw ZendureError.homeAssistantRedirect
                    default: throw ZendureError.badResponse(http.statusCode)
                    }
                }
                return .success(try HomeAssistantCT.parse(data, at: now()))
            }
        } catch {
            return .failure(error)
        }
    }

    /// Enregistre (ou efface, si vide) le jeton Home Assistant dans le trousseau.
    func saveHomeAssistantToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            credentials.delete(account: KeychainHelper.homeAssistantTokenAccount)
            homeAssistantToken = nil
        } else {
            credentials.save(trimmed, account: KeychainHelper.homeAssistantTokenAccount)
            homeAssistantToken = trimmed
        }
        hasHomeAssistantToken = homeAssistantToken != nil
    }

    func loadHomeAssistantToken() -> String? {
        homeAssistantToken
    }

    // MARK: - 24/7 collector

    /// Enregistre (ou efface, si vide) le jeton du collecteur dans le trousseau,
    /// puis relit l'historique : un collecteur protégé refusait peut-être l'ancien.
    func saveCollectorToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            credentials.delete(account: KeychainHelper.collectorTokenAccount)
            collectorToken = nil
        } else {
            credentials.save(trimmed, account: KeychainHelper.collectorTokenAccount)
            collectorToken = trimmed
        }
        hasCollectorToken = collectorToken != nil
        lastServerFetch = .distantPast
        pushedSettings = nil
        settingsRetry = nil
        settingsEpoch += 1
        Task { await refreshHistoryFromServer() }
    }

    /// Un calage seul ne se renvoie pas plus souvent : il bouge un peu à chaque calcul.
    static let gainOnlyPushInterval: TimeInterval = 15 * 60
    /// Attente avant de renvoyer après un échec ; plus longue pour un
    /// collecteur trop ancien pour connaître `/settings` (404).
    static let settingsRetryDelay: TimeInterval = 10 * 60
    static let settingsUnsupportedDelay: TimeInterval = 3600

    /// Publie l'installation sur le collecteur pour l'app iPhone, si elle a
    /// changé depuis le dernier envoi. Sans collecteur, ne fait rien.
    /// Renvoie vrai quand un envoi a réussi.
    @discardableResult
    func pushInstallationSettings(_ settings: InstallationSettings) async -> Bool {
        let server = historyServer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty, let url = URL(string: "http://\(server)/settings") else { return false }
        guard !isPushingSettings else {
            queuedSettings = settings
            return false
        }
        let moment = now()
        if let pushed = pushedSettings {
            if pushed.settings.hasSameContent(as: settings) { return false }
            if pushed.settings.differsOnlyByGain(from: settings),
               moment.timeIntervalSince(pushed.at) < Self.gainOnlyPushInterval { return false }
        }
        // Le calage bouge à chaque calcul : il ne relance pas un envoi en échec.
        if let retry = settingsRetry, moment < retry.after,
           retry.settings.hasSameContent(as: settings) || retry.settings.differsOnlyByGain(from: settings) {
            return false
        }
        guard let body = try? settings.encoded(), body.count <= InstallationSettings.maxBytes else {
            settingsRetry = (settings, moment.addingTimeInterval(Self.settingsUnsupportedDelay))
            return false
        }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let epoch = settingsEpoch
        isPushingSettings = true
        let status: Int?
        do {
            status = (try await collectorData(for: request).1 as? HTTPURLResponse)?.statusCode
        } catch {
            status = nil
        }
        isPushingSettings = false
        var sent = false
        // Collecteur ou jeton changé pendant l'envoi : ce résultat ne le concerne plus.
        if epoch == settingsEpoch {
            if status == 200 {
                pushedSettings = (settings, moment)
                settingsRetry = nil
                sent = true
            } else {
                let delay = status == 404 || status == 405 || status == 501
                    ? Self.settingsUnsupportedDelay : Self.settingsRetryDelay
                settingsRetry = (settings, moment.addingTimeInterval(delay))
            }
        }
        if let queued = queuedSettings {
            queuedSettings = nil
            if await pushInstallationSettings(queued) { sent = true }
        }
        return sent
    }

    /// Requête vers le collecteur. Avec un jeton, il part en `Bearer` et une
    /// redirection n'est jamais suivie, pour qu'il ne parte pas vers un autre hôte.
    private func collectorData(from url: URL) async throws -> (Data, URLResponse) {
        try await collectorData(for: URLRequest(url: url))
    }

    private func collectorData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let result: (Data, URLResponse)
        if let token = collectorToken {
            var request = request
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            result = try await transport.dataWithoutRedirects(for: request)
        } else if request.httpMethod == nil || request.httpMethod == "GET" {
            result = try await transport.data(from: request.url!)
        } else {
            // Un corps n'est jamais rejoué vers l'hôte d'une redirection.
            result = try await transport.dataWithoutRedirects(for: request)
        }
        let status = (result.1 as? HTTPURLResponse)?.statusCode
        collectorUnauthorized = status == 401
        if status == 401 { throw ZendureError.badResponse(401) }
        return result
    }

    /// Refreshes daily history + today's energy from the optional collector,
    /// at most once a minute. Silently falls back to local data when absent.
    func refreshHistoryFromServer() async {
        let server = historyServer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty else {
            historyFromServer = false
            return
        }
        guard now().timeIntervalSince(lastServerFetch) >= 60 else { return }
        lastServerFetch = now()

        struct ServerDay: Decodable { let day: String; let wh: Double }
        struct ServerToday: Decodable { let day: String; let wh: Double }

        do {
            guard let dailyURL = URL(string: "http://\(server)/daily?days=90"),
                  let todayURL = URL(string: "http://\(server)/today") else { return }
            let (dailyData, _) = try await collectorData(from: dailyURL)
            let (todayData, _) = try await collectorData(from: todayURL)
            let days = try JSONDecoder().decode([ServerDay].self, from: dailyData)
            let today = try JSONDecoder().decode(ServerToday.self, from: todayData)

            var merged = days.compactMap { entry -> DayEnergy? in
                guard let date = DayKey.date(from: entry.day) else { return nil }
                return DayEnergy(day: entry.day, date: date, wh: entry.wh)
            }
            // Le collecteur peut avoir démarré après l'app : garder le meilleur
            // des deux mondes pour les jours où l'app a compté davantage.
            for local in collectDailyEnergy() {
                if let index = merged.firstIndex(where: { $0.day == local.day }) {
                    if local.wh > merged[index].wh {
                        merged[index] = local
                    }
                } else {
                    merged.append(local)
                }
            }
            dailyEnergy = Array(merged.sorted { $0.date < $1.date }.suffix(14))
            accumulator.mergeSolarWh(today.wh)
            energyTodayWh = accumulator.solarWh
            historyFromServer = true
            await loadServerCurves(day: todayCurves.day, force: true)
        } catch {
            historyFromServer = false
        }
    }

    // MARK: - Daily energy

    private func accumulateEnergy(_ state: DeviceState) {
        let date = state.updatedAt
        let day = Self.dayKey(date)
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        let peakBefore = accumulator.peakW

        // En cloud, les échantillons sont datés du dernier rapport MQTT : ils
        // peuvent être espacés jusqu'au cycle getAll (60 s) — un maxDt calé sur
        // pollInterval*3 (15 s par défaut) ne créditerait presque rien.
        let maxDt = connectionMode == .cloud ? Self.cloudStaleAfter : pollInterval * 3
        // Consommation maison : sortie SolarFlow + bilan CT (hors charge
        // secteur) quand le compteur répond, sortie seule sinon.
        let home = ctReport.map {
            EnergyMath.homeTotal(ctTotal: $0.totalPower, gridIn: state.gridInputPower,
                                 outputHome: state.outputHomePower)
        } ?? state.outputHomePower
        let homePeakBefore = accumulator.homePeakW
        if todayCurves.day != day {
            persistTodayCurves()
            todayCurves = DayCurves(day: day)
        }
        todayCurves.ingest(DayCurves.Sample(
                               solar: state.solarInputPower,
                               home: home,
                               battery: -state.batteryFlow,
                               soc: state.electricLevel,
                               gridToHome: ctReport.map {
                                   EnergyMath.gridToHome(ctTotal: $0.totalPower,
                                                         gridIn: state.gridInputPower)
                               }),
                           at: date,
                           minuteOfDay: (comps.hour ?? 0) * 60 + (comps.minute ?? 0),
                           maxDt: maxDt)
        accumulator.ingest(solar: state.solarInputPower,
                           charge: state.outputPackPower,
                           gridIn: state.gridInputPower,
                           home: home,
                           at: date, dayKey: day,
                           minuteOfDay: (comps.hour ?? 0) * 60 + (comps.minute ?? 0),
                           maxDt: maxDt)

        energyDay = accumulator.day
        energyTodayWh = accumulator.solarWh
        storedTodayWh = accumulator.storedWh
        gridTodayWh = accumulator.gridWh
        todayCurve = accumulator.curve
        peakTodayW = accumulator.peakW
        todayHomeCurve = accumulator.homeCurve
        homePeakTodayW = accumulator.homePeakW

        defaults.set(energyTodayWh, forKey: "energyWh-\(day)")
        defaults.set(storedTodayWh, forKey: "storedWh-\(day)")
        defaults.set(gridTodayWh, forKey: "gridWh-\(day)")
        if peakTodayW > peakBefore {
            defaults.set(peakTodayW, forKey: "peakW-\(day)")
        }
        if homePeakTodayW > homePeakBefore {
            defaults.set(homePeakTodayW, forKey: "homePeakW-\(day)")
        }
        if date.timeIntervalSince(lastCurveSave) >= 60 {
            lastCurveSave = date
            defaults.set(todayCurve, forKey: "solarCurve-\(day)")
            defaults.set(todayHomeCurve, forKey: "homeCurve-\(day)")
            persistTodayCurves()
        }

        // Keep today's bar in the history card live.
        if let index = dailyEnergy.firstIndex(where: { $0.day == day }) {
            dailyEnergy[index] = DayEnergy(day: day, date: dailyEnergy[index].date, wh: energyTodayWh)
        } else {
            reloadDailyEnergy()
        }
        energyRevision += 1
    }

    /// All stored days (≤ 90, pruned), oldest first.
    private func collectDailyEnergy() -> [DayEnergy] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -90, to: now())!

        var days: [DayEnergy] = []
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix("energyWh-") {
            let dayString = String(key.dropFirst("energyWh-".count))
            guard let date = DayKey.date(from: dayString) else { continue }
            if date < cutoff {
                defaults.removeObject(forKey: key)
                continue
            }
            let wh = (value as? Double) ?? (value as? NSNumber)?.doubleValue ?? 0
            days.append(DayEnergy(day: dayString, date: date, wh: wh))
        }
        return days.sorted { $0.date < $1.date }
    }

    /// Rebuilds the history card data (last 14 days).
    private func reloadDailyEnergy() {
        dailyEnergy = Array(collectDailyEnergy().suffix(14))
    }

    /// Clé de jour en fuseau LOCAL — la courbe 5 min et l'historique raisonnent
    /// en heure locale ; l'ancien format ISO8601 basculait le jour à minuit UTC.
    static func dayKey(_ date: Date) -> String {
        DayKey.string(from: date)
    }

    /// Inverse de `dayKey` : minuit local du jour `yyyy-MM-dd`.
    static func date(fromDayKey key: String) -> Date? {
        DayKey.date(from: key)
    }

    // MARK: - Alertes batterie (par appareil)

    /// Faible / pleine jugées sur chaque SolarFlow, pas sur la moyenne : un
    /// appareil vide à côté d'un plein (moyenne 55 %) doit quand même alerter.
    /// Avec un seul appareil, textes et identifiants restent ceux d'avant.
    private func checkBatteryAlerts(_ readings: [DeviceReading]) {
        batteryAlerts.keep(ids: Set(readings.map(\.id)))
        let several = readings.count > 1
        for (index, reading) in readings.enumerated() {
            guard let state = reading.state, let soc = state.electricLevel else { continue }
            let label = String(localized: "SolarFlow \(index + 1)")
            let suffix = several ? "-\(reading.id)" : ""
            for event in batteryAlerts.evaluate(id: reading.id, soc: soc, socMax: state.socMax,
                                                lowThreshold: lowSocThreshold) {
                switch event {
                case .low where lowSocAlertEnabled:
                    let body = String(localized: "Niveau de charge :") + " \(Int(soc)) % ("
                        + String(localized: "seuil") + " : \(Int(lowSocThreshold)) %)"
                    notify(id: "low-soc" + suffix,
                           title: several ? String(localized: "Batterie faible — \(label)")
                                          : String(localized: "Batterie SolarFlow faible"),
                           body: body)
                case .full where notifyFullBattery:
                    notify(id: "full-battery" + suffix,
                           title: several ? String(localized: "Batterie pleine — \(label)")
                                          : String(localized: "Batterie SolarFlow pleine"),
                           body: String(localized: "Niveau de charge : \(Int(soc)) %"))
                default:
                    break
                }
            }
        }
    }

    // MARK: - Notifications optionnelles

    private func checkExtraNotifications(_ state: DeviceState) {
        if notifyGridDraw, state.gridInputPower > 50, state.solarInputPower > 100,
           now().timeIntervalSince(lastGridDrawNotify) > 3600 {
            lastGridDrawNotify = now()
            notify(id: "grid-draw",
                   title: String(localized: "Tirage réseau inattendu"),
                   body: String(localized: "Le SolarFlow tire \(Format.watts(state.gridInputPower)) du réseau alors que le solaire produit \(Format.watts(state.solarInputPower))."))
        }
        if notifyDailyRecord, energyDay != recordNotifiedDay, dailyEnergy.count >= 4 {
            let previousBest = dailyEnergy.filter { $0.day != energyDay }.map(\.wh).max() ?? 0
            if previousBest > 0, energyTodayWh > previousBest {
                recordNotifiedDay = energyDay
                notify(id: "daily-record",
                       title: String(localized: "Record de production battu !"),
                       body: String(localized: "\(Format.kilowattHours(energyTodayWh)) aujourd'hui — ancien record : \(Format.kilowattHours(previousBest))."))
            }
        }
    }

    private func notify(id: String, title: String, body: String) {
        notifier.add(identifier: id, title: title, body: body)
    }

    // MARK: - Statistiques

    /// Production d'hier (Wh), si connue.
    var yesterdayWh: Double? {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now()) else { return nil }
        let wh = defaults.double(forKey: "energyWh-\(Self.dayKey(yesterday))")
        return wh > 0 ? wh : nil
    }

    // MARK: - Courbes du jour

    private static func legacyDayCurves(_ day: String,
                                        from defaults: UserDefaults) -> DayCurves? {
        guard let data = defaults.data(forKey: "dayCurves-\(day)") else { return nil }
        return try? JSONDecoder().decode(DayCurves.self, from: data)
    }

    private static func saveDayCurves(_ curves: DayCurves, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(curves) else { return }
        defaults.set(data, forKey: "dayCurves-\(curves.day)")
    }

    /// Courbes du jour à afficher : les mesures de ce Mac complétées par celles
    /// du collecteur 24/7 (heures où l'app ne tournait pas).
    var mergedTodayCurves: DayCurves {
        serverCurves[todayCurves.day].map { todayCurves.merging($0) } ?? todayCurves
    }

    /// Courbes d'un jour (`yyyy-MM-dd`) : celles de l'app (en cours pour
    /// aujourd'hui, EnergyStore sinon), fusionnées avec celles du collecteur
    /// 24/7 quand il en a — nil si personne n'a rien enregistré ce jour-là.
    func loadDayCurves(for day: String) async -> DayCurves? {
        let local = day == todayCurves.day ? todayCurves : await energyStore.curves(for: day)
        switch (local, serverCurves[day]) {
        case let (local?, remote?): return local.merging(remote)
        case let (local?, nil): return local
        case let (nil, remote?): return remote
        case (nil, nil): return nil
        }
    }

    /// Jours disposant de courbes (app ou collecteur), du plus ancien au plus
    /// récent — l'index de l'EnergyStore remplace le parcours de toutes les
    /// clés UserDefaults.
    func loadCurveDays() async -> [String] {
        let stored = await energyStore.curveDays()
        return Array(Set(stored).union(serverCurveDays).union([todayCurves.day])).sorted()
    }

    /// Courbes du jour sauvegardées : clé UserDefaults (inchangée, pour un
    /// retour à une version antérieure) et EnergyStore, avec les Wh du jour
    /// quand l'accumulateur parle du même jour (à la bascule de minuit, ce
    /// sont encore ceux de la veille : son total final).
    private func persistTodayCurves() {
        Self.saveDayCurves(todayCurves, to: defaults)
        let curves = todayCurves
        let solarWh: Double? = accumulator.day == curves.day ? accumulator.solarWh : nil
        enqueueEnergyStore { await $0.record(day: curves.day, curves: curves, solarWh: solarWh) }
    }

    /// Import non destructif des clés UserDefaults dans l'EnergyStore. Fait
    /// à chaque lancement (idempotent, fusion seule, aucune clé supprimée) :
    /// les jours écrits par une version antérieure pendant un retour en
    /// arrière rejoignent ainsi le magasin. `energyStoreVersion` marque le
    /// premier import complet.
    private func importLegacyEnergy(_ legacy: EnergyStore.LegacySnapshot) {
        let defaults = self.defaults
        let now = self.now()
        enqueueEnergyStore { [weak self] store in
            let report = await store.importLegacy(legacy)
            if report.succeeded, defaults.integer(forKey: "energyStoreVersion") < EnergyStore.schemaVersion {
                defaults.set(EnergyStore.schemaVersion, forKey: "energyStoreVersion")
            }
            await store.prune(now: now)
            self?.energyRevision += 1
        }
    }

    /// Enchaîne un travail sur l'EnergyStore après les précédents : l'import
    /// passe avant la première sauvegarde, les sauvegardes dans l'ordre.
    private func enqueueEnergyStore(_ work: @escaping @MainActor (EnergyStore) async -> Void) {
        let previous = energyStoreWork
        let store = energyStore
        energyStoreWork = Task { @MainActor in
            await previous?.value
            await work(store)
        }
    }

    /// Attend la fin des travaux EnergyStore en cours (tests).
    func energyStoreSettled() async {
        while let work = energyStoreWork {
            await work.value
            if work == energyStoreWork { return }
        }
    }

    /// Charge les courbes d'un jour depuis le collecteur (s'il est configuré).
    /// Un jour passé ne change plus : il n'est téléchargé qu'une fois ;
    /// aujourd'hui est rechargé à chaque rafraîchissement (`force`). Un
    /// collecteur ancien, sans `/curves`, est simplement ignoré.
    func loadServerCurves(day: String, force: Bool = false) async {
        let server = historyServer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty else { return }
        if !force, serverCurves[day] != nil { return }
        guard let curvesURL = URL(string: "http://\(server)/curves?day=\(day)"),
              let daysURL = URL(string: "http://\(server)/days") else { return }
        if let (data, response) = try? await collectorData(from: curvesURL),
           (response as? HTTPURLResponse)?.statusCode == 200,
           let curves = try? JSONDecoder().decode(DayCurves.self, from: data),
           curves.day == day, curves.isValid, isCurrentServer(server) {
            serverCurves[day] = curves
        }
        if let (data, _) = try? await collectorData(from: daysURL),
           let days = try? JSONDecoder().decode([String].self, from: data), isCurrentServer(server) {
            serverCurveDays = days
        }
    }

    /// Faux quand l'adresse du collecteur a changé pendant une requête : sa
    /// réponse vient de l'ancien et ne doit pas être gardée.
    private func isCurrentServer(_ server: String) -> Bool {
        historyServer.trimmingCharacters(in: .whitespacesAndNewlines) == server
    }

    /// Totaux par jour pour `days` : ceux de l'app (jour en cours et
    /// EnergyStore) fusionnés avec ceux du collecteur déjà chargés.
    func loadDayTotals(for days: [String]) async -> [String: DayTotals] {
        let today = todayCurves.day
        var local = await energyStore.totals(for: days.filter { $0 != today })
        if days.contains(todayCurves.day) {
            local[todayCurves.day] = DayTotals(curves: mergedTodayCurves)
        }
        var result: [String: DayTotals] = [:]
        for day in days {
            // Courbes du collecteur déjà en mémoire : elles portent la base de
            // l'autosuffisance, absente des `/totals` d'un collecteur ancien.
            if day != today, let curves = serverCurves[day] {
                let remote = DayTotals(curves: curves)
                local[day] = local[day]?.merging(remote) ?? remote
            }
            switch (local[day], serverTotals[day]) {
            case let (local?, remote?): result[day] = local.merging(remote)
            case let (local?, nil): result[day] = local
            case let (nil, remote?): result[day] = remote
            case (nil, nil): break
            }
        }
        return result
    }

    /// Charge les totaux du collecteur pour `days`. Les jours passés ne
    /// changent plus : seuls ceux qui manquent sont demandés, plus aujourd'hui.
    /// Un collecteur ancien, sans `/totals`, est ignoré (données du Mac seules).
    func loadServerTotals(for days: [String]) async {
        let server = historyServer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !server.isEmpty, let first = days.first, let last = days.last else { return }
        let today = todayCurves.day
        guard first <= today else { return }
        let end = min(last, today)
        let missing = days.filter { $0 <= end && ($0 == today || serverTotals[$0] == nil) }
        guard !missing.isEmpty,
              let url = URL(string: "http://\(server)/totals?from=\(missing.first!)&to=\(missing.last!)"),
              let (data, response) = try? await collectorData(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let rows = try? JSONDecoder().decode([DayTotals].self, from: data),
              isCurrentServer(server) else { return }
        for row in rows where days.contains(row.day) {
            serverTotals[row.day] = row
        }
    }

    /// Purge les clés auxiliaires par jour sorties de l'historique.
    private func pruneAuxKeys() {
        let keep = Set(collectDailyEnergy().suffix(15).map(\.day))
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix("solarCurve-") || key.hasPrefix("peakW-")
            || key.hasPrefix("storedWh-") || key.hasPrefix("gridWh-")
            || key.hasPrefix("homeCurve-") || key.hasPrefix("homePeakW-")
            || key.hasPrefix("dayCurves-") {
            let day = String(key.split(separator: "-", maxSplits: 1)[1])
            if !keep.contains(day), day != energyDay {
                defaults.removeObject(forKey: key)
            }
        }
    }

    private func append(_ value: Double, to history: inout [Double]) {
        history.append(value)
        if history.count > historyCapacity {
            history.removeFirst(history.count - historyCapacity)
        }
    }
}
