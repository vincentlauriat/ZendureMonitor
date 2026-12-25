import Foundation
import SwiftUI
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

/// État publié, réglages, cycle de relevé. Le reste vit dans les extensions de
/// `Sources/Monitoring/` (appareils, cloud, Smart CT, collecteur, énergie,
/// alertes, widget, réveil). Swift ne partage pas `private` entre fichiers :
/// l'état interne est donc visible du module, mais seules ces extensions
/// l'écrivent.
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
    @Published var todayCurves: DayCurves
    /// Courbes reçues du collecteur 24/7 (par jour) et jours qu'il connaît :
    /// fusionnées avec les courbes locales pour combler les heures où ce Mac
    /// était éteint.
    @Published var serverCurves: [String: DayCurves] = [:] {
        didSet { energyRevision += 1 }
    }
    /// Totaux quotidiens du collecteur 24/7 (vue Semaine / Mois / Année).
    @Published var serverTotals: [String: DayTotals] = [:] {
        didSet { energyRevision += 1 }
    }
    /// Jours reçus du collecteur avant leur fin : à redemander une fois passés
    /// (le Mac a pu dormir jusqu'au lendemain).
    var unfinishedServerCurves: Set<String> = []
    var unfinishedServerTotals: Set<String> = []
    @Published var serverCurveDays: [String] = [] {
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
    @Published var energyRevision = 0

    // MARK: - Cloud mode

    /// Phase courante de la session cloud (pour l'UI des réglages).
    @Published var cloudPhase: CloudService.Phase = .notConfigured
    /// Appareils du compte cloud (deviceList) — tous agrégés.
    @Published var cloudDevices: [ZendureDevice] = []
    /// Dernier état cloud fusionné de chaque appareil (clé = deviceKey).
    var cloudStates: [String: CloudDeviceState] = [:]
    var cloudService: CloudService?
    /// Au-delà de cet âge, l'instantané cloud est considéré périmé (le poll
    /// getAll tourne à 60 s : 3 cycles manqués = vraie coupure).
    static let cloudStaleAfter: TimeInterval = 180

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
    var homeAssistantToken: String?
    /// Un jeton HA est-il enregistré ? (le jeton lui-même n'est jamais publié)
    @Published var hasHomeAssistantToken = false
    /// Jeton du collecteur 24/7 (`COLLECTOR_TOKEN`), lu une fois dans le trousseau.
    var collectorToken: String?
    /// Un jeton de collecteur est-il enregistré ?
    @Published var hasCollectorToken = false
    /// Le collecteur a refusé le jeton (HTTP 401) : il répond, mais pas à nous.
    @Published var collectorUnauthorized = false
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
    var lastPrimaryAttempt: Date = .distantPast
    /// Échecs locaux consécutifs (hôte principal ET secours) — la bascule
    /// automatique vers le cloud se déclenche au deuxième.
    var localFailureStreak = 0
    /// Dernière sonde de l'hôte local en mode Cloud (bascule auto retour).
    var lastLocalProbe: Date = .distantPast
    let defaults: UserDefaults
    let transport: HTTPTransport
    let now: () -> Date
    /// Attente injectable (délai de réveil) : les tests l'enregistrent au
    /// lieu de dormir.
    let sleep: (Duration) async -> Void
    let notifier: Notifier
    let widgets: WidgetReloader
    let credentials: CredentialStore
    /// Historique local sur fichiers (2 ans) — voir EnergyStore. Les clés
    /// UserDefaults restent écrites en parallèle (retour à une version
    /// antérieure).
    let energyStore: EnergyStore
    /// Travaux EnergyStore enchaînés dans l'ordre d'émission.
    var energyStoreWork: Task<Void, Never>?
    /// Faux en tests : ni boucle de poll, ni observateur de réveil, ni
    /// session cloud, ni demande d'autorisation au lancement.
    let startLoops: Bool
    /// Logique pure des cumuls du jour (Wh, courbe, pic) — voir DailyAccumulator.
    var accumulator: DailyAccumulator
    var energyDay: String
    /// Alertes batterie faible / pleine, suivies appareil par appareil.
    var batteryAlerts = BatteryAlerts()
    var lastWidgetReload: Date = .distantPast
    var lastServerFetch: Date = .distantPast
    /// Réglages d'installation déjà envoyés au collecteur, et quand.
    var pushedSettings: (settings: InstallationSettings, at: Date)?
    /// Après un échec, le même contenu n'est pas renvoyé avant cette date.
    var settingsRetry: (settings: InstallationSettings, after: Date)?
    var isPushingSettings = false
    /// Réglages arrivés pendant un envoi : envoyés juste après.
    var queuedSettings: InstallationSettings?
    /// Change avec le collecteur ou son jeton : un envoi parti avant ne compte plus.
    var settingsEpoch = 0
    var lastCurveSave: Date = .distantPast
    var lastGridDrawNotify: Date = .distantPast
    var recordNotifiedDay = ""
    /// Détection de panne de l'installation entière (aucun appareil ne répond).
    private var watchdog = OutageWatchdog()
    /// Détection par appareil (clé = DeviceReading.id) : un SolarFlow muet ou
    /// à l'arrêt en plein jour se noierait dans la somme des autres.
    var deviceWatchdogs: [String: OutageWatchdog] = [:]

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

        observeWake()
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
    func scheduleRestart() {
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

    func append(_ value: Double, to history: inout [Double]) {
        history.append(value)
        if history.count > historyCapacity {
            history.removeFirst(history.count - historyCapacity)
        }
    }
}
