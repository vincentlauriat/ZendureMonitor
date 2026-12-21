import SwiftUI
import ZendureCore

/// Panneaux des Réglages (⌘,).
enum SettingsPane: String {
    case general, menuBar, connection, installation, notifications, advanced
}

/// Fenêtre Réglages, six panneaux : Général, Barre des menus, Connexion,
/// Installation, Notifications, Avancé. Le pilotage de la batterie n'est plus
/// ici : écran Appareils → « Ajuster les limites… ». Le titre de la fenêtre
/// suit le panneau choisi, qui est restauré à la réouverture.
struct SettingsView: View {
    @EnvironmentObject var monitor: Monitor
    @AppStorage("settingsPane") private var pane: SettingsPane = .general

    var body: some View {
        TabView(selection: $pane) {
            GeneralSettingsPane()
                .tabItem { Label("Général", systemImage: "gearshape") }
                .tag(SettingsPane.general)
            MenuBarSettingsPane()
                .tabItem { Label("Barre des menus", systemImage: "menubar.rectangle") }
                .tag(SettingsPane.menuBar)
            ConnectionSettingsPane()
                .tabItem { Label("Connexion", systemImage: "antenna.radiowaves.left.and.right") }
                .tag(SettingsPane.connection)
            InstallationSettingsPane()
                .tabItem { Label("Installation", systemImage: "house") }
                .tag(SettingsPane.installation)
            NotificationSettingsPane()
                .tabItem { Label("Notifications", systemImage: "bell.badge") }
                .tag(SettingsPane.notifications)
            AdvancedSettingsPane()
                .tabItem { Label("Avancé", systemImage: "gearshape.2") }
                .tag(SettingsPane.advanced)
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Général

private struct GeneralSettingsPane: View {
    @EnvironmentObject var monitor: Monitor
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Général") {
                Toggle("Lancer au démarrage de la session", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        loginError = LoginItem.set(enabled: enabled)
                        if loginError != nil { launchAtLogin = LoginItem.isEnabled }
                    }
                if let loginError {
                    Label(loginError, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text("Les mesures ne sont relevées que pendant que l'app est ouverte : la quitter arrête la collecte des données (sauf avec un collecteur 24/7).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Économies") {
                if monitor.offPeakEnabled {
                    TextField("Prix heures pleines (€/kWh)", value: $monitor.kwhPrice,
                              format: .number.precision(.fractionLength(0...4)))
                } else {
                    TextField("Prix du kWh (€)", value: $monitor.kwhPrice, format: .number.precision(.fractionLength(0...4)))
                }
                TextField("Facteur CO₂ (g/kWh)", value: $monitor.co2Factor, format: .number)
                Text("Servent aux estimations « € économisés » et « CO₂ évité » du tableau de bord.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            OffPeakSection()
            PermissionsSection()
        }
        .formStyle(.grouped)
    }
}

// MARK: - Heures creuses

/// Heures pleines / heures creuses : un prix pour les heures creuses et une
/// ou deux plages horaires. Désactivé, le prix du kWh reste unique.
private struct OffPeakSection: View {
    @EnvironmentObject var monitor: Monitor

    var body: some View {
        Section("Heures creuses") {
            Toggle("Tarif heures pleines / heures creuses", isOn: $monitor.offPeakEnabled)
            if monitor.offPeakEnabled {
                TextField("Prix heures creuses (€/kWh)", value: $monitor.offPeakPrice,
                          format: .number.precision(.fractionLength(0...4)))
                ForEach(monitor.offPeakRanges.indices, id: \.self) { index in
                    rangeRow(index)
                }
                if monitor.offPeakRanges.count < 2 {
                    Button("Ajouter une deuxième plage") {
                        monitor.offPeakRanges.append(Self.secondRange(after: monitor.offPeakRanges[0]))
                    }
                }
                Text("Le prix du kWh ci-dessus devient celui des heures pleines. Les projections comptent l'énergie prise au réseau au prix de son heure ; les économies du jour restent au prix des heures pleines.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func rangeRow(_ index: Int) -> some View {
        HStack {
            Text("Plage \(index + 1)")
            Spacer()
            quarterPicker("De", index, \.startMinute)
            quarterPicker("à", index, \.endMinute)
            if index > 0 {
                Button {
                    monitor.offPeakRanges.remove(at: index)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help(Text("Supprimer la plage"))
                .accessibilityLabel(Text("Supprimer la plage"))
            }
        }
    }

    /// Heures au quart d'heure : la granularité des projections et des
    /// contrats heures creuses.
    static let quarters = Array(stride(from: 0, to: 1440, by: 15))

    private func quarterPicker(_ label: LocalizedStringKey, _ index: Int,
                               _ keyPath: WritableKeyPath<Tariff.TimeRange, Int>) -> some View {
        // Libellé à part : dans un formulaire groupé, celui du `Picker` élargit la
        // ligne au-delà de la fenêtre.
        HStack(spacing: 4) {
            Text(label)
            Picker(label, selection: Binding(
                get: {
                    guard monitor.offPeakRanges.indices.contains(index) else { return 0 }
                    let minute = monitor.offPeakRanges[index][keyPath: keyPath]
                    return Int((Double(minute) / 15).rounded()) * 15 % 1440
                },
                set: { minute in
                    guard monitor.offPeakRanges.indices.contains(index) else { return }
                    monitor.offPeakRanges[index][keyPath: keyPath] = minute
                })) {
                ForEach(Self.quarters, id: \.self) { minute in
                    Text(verbatim: String(format: "%02d:%02d", minute / 60, minute % 60)).tag(minute)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    /// Deuxième plage proposée : en soirée (20:00–22:00, soleil couché ou
    /// bas), sinon tôt le matin, sinon en pleine nuit — la première qui ne
    /// chevauche pas la plage déjà saisie. Une plage de midi chevaucherait la
    /// production solaire : la charge réseau y serait peu utile. C'est un
    /// point de départ, à remplacer par les horaires du contrat.
    static func secondRange(after first: Tariff.TimeRange) -> Tariff.TimeRange {
        let candidates = [Tariff.TimeRange(start: (20, 0), end: (22, 0)),
                          Tariff.TimeRange(start: (6, 0), end: (8, 0)),
                          Tariff.TimeRange(start: (2, 0), end: (4, 0))]
        return candidates.first { candidate in
            !quarters.contains { candidate.contains(minuteOfDay: $0) && first.contains(minuteOfDay: $0) }
        } ?? candidates[0]
    }
}

// MARK: - Barre des menus

/// Clés UserDefaults lues par la barre des menus et son panneau.
enum MenuBarSettingsKey {
    static let showExtra = "showMenuBarExtra"
    static let panelSolar = "panelShowSolar"
    static let panelBattery = "panelShowBattery"
    static let panelHome = "panelShowHome"
    static let panelGrid = "panelShowGrid"
    static let panelFlow = "panelShowFlow"
}

private struct MenuBarSettingsPane: View {
    @EnvironmentObject var monitor: Monitor
    @AppStorage(MenuBarSettingsKey.showExtra) private var showExtra = true
    @AppStorage(MenuBarSettingsKey.panelSolar) private var panelSolar = true
    @AppStorage(MenuBarSettingsKey.panelBattery) private var panelBattery = true
    @AppStorage(MenuBarSettingsKey.panelHome) private var panelHome = true
    @AppStorage(MenuBarSettingsKey.panelGrid) private var panelGrid = true
    @AppStorage(MenuBarSettingsKey.panelFlow) private var panelFlow = true

    var body: some View {
        Form {
            Section {
                Toggle("Afficher dans la barre des menus", isOn: $showExtra)
                Text("Masquée, l'app reste accessible par le Dock et sa fenêtre principale.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Libellé dans la barre des menus") {
                Toggle("Production solaire (W)", isOn: $monitor.showSolarInBar)
                Toggle("Niveau de batterie (%)", isOn: $monitor.showBatteryInBar)
                Toggle("Consommation maison (W)", isOn: $monitor.showHomeInBar)
                Text("Tout décocher n'affiche que l'icône ☀️.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!showExtra)
            Section("Lignes du panneau") {
                Toggle("Production solaire", isOn: $panelSolar)
                Toggle("Batterie", isOn: $panelBattery)
                Toggle("Maison", isOn: $panelHome)
                Toggle("Réseau", isOn: $panelGrid)
                Toggle("Flux", isOn: $panelFlow)
                Text("Lignes affichées dans le panneau qui s'ouvre depuis la barre des menus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(!showExtra)
        }
        .formStyle(.grouped)
    }
}

// MARK: - Connexion

private struct ConnectionSettingsPane: View {
    @EnvironmentObject var monitor: Monitor
    @StateObject private var discovery = DeviceDiscovery()
    /// Résultat du dernier test, par hôte.
    @State private var testResults: [String: (ok: Bool, text: String)] = [:]
    @State private var testing = false
    @State private var collectorTokenDraft = ""
    /// Options avancées repliées par défaut ; l'état est mémorisé.
    @AppStorage("connectionOptionsExpanded") private var optionsExpanded = false

    /// Résumé des options avancées, lisible sans les déplier.
    private var optionsSummary: String {
        var parts: [String] = []
        if monitor.connectionMode == .local,
           !monitor.fallbackHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(String(localized: "Secours"))
        }
        if !monitor.historyServer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(String(localized: "Collecteur"))
        }
        parts.append("\(Int(monitor.pollInterval)) s")
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Form {
            Section("Source des données") {
                Picker("Source", selection: $monitor.connectionMode) {
                    ForEach(ConnectionMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(monitor.connectionMode == .local
                     ? "Lecture directe sur le réseau local : recommandé."
                     : "Via les serveurs Zendure, en lecture seule.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Basculer automatiquement", isOn: $monitor.autoSwitchMode)
                    .help("Passe en Cloud quand le SolarFlow ne répond plus en local (typiquement hors du réseau domestique) et revient en local dès qu'il répond à nouveau. Nécessite une Cloud Key enregistrée.")
            }
            if monitor.connectionMode == .cloud {
                CloudSettingsSection()
            } else {
            Section("Appareils SolarFlow") {
                ForEach(Array(monitor.deviceHosts.enumerated()), id: \.offset) { index, _ in
                    HStack {
                        TextField("Adresse IP ou nom d'hôte", text: hostBinding(index),
                                  prompt: Text("192.168.1.xx ou Zendure-….local"))
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                        if monitor.deviceHosts.count > 1 {
                            Button {
                                monitor.deviceHosts.remove(at: index)
                                testResults = [:]
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Retirer cet appareil")
                        }
                    }
                    if let result = testResults[monitor.deviceHosts[index].trimmingCharacters(in: .whitespacesAndNewlines)] {
                        Label(result.text, systemImage: result.ok ? "checkmark.circle" : "xmark.circle")
                            .foregroundStyle(result.ok ? .green : .red)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack {
                    Button("Ajouter un appareil") { monitor.deviceHosts.append("") }
                    Button(discovery.isSearching ? "Recherche…" : "Rechercher sur le réseau") {
                        discovery.start()
                    }
                    .disabled(discovery.isSearching)

                    Button(testing ? "Test…" : "Tester") { runTest() }
                        .disabled(testing || monitor.configuredHosts.isEmpty)
                }

                // Le Smart CT s'annonce aussi en Bonjour (même préfixe
                // « Zendure ») : il a sa propre section, on l'écarte ici.
                ForEach(discovery.devices.filter { !$0.name.lowercased().contains("smartmeter") }) { device in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(device.name).font(.callout)
                            Text(device.host).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if monitor.configuredHosts.contains(device.host) {
                            Text("Ajouté").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Button("Ajouter") { add(host: device.host) }
                        }
                    }
                }
                if discovery.hasSearched, !discovery.isSearching, discovery.devices.isEmpty {
                    Label {
                        Text("Aucun appareil trouvé. Vérifiez que le SolarFlow est sur le même réseau, et que son API locale est active (app Zendure : ajouter un HEMS puis le quitter).")
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "magnifyingglass")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if monitor.deviceHosts.count > 1 {
                    Text("L'app affiche le total de l'installation et le détail par appareil. L'hôte de secours s'applique au premier.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .onAppear {
                // Toujours au moins une ligne à remplir (première installation).
                if monitor.deviceHosts.isEmpty { monitor.deviceHosts = [""] }
            }
            }
            Section {
                DisclosureGroup(isExpanded: $optionsExpanded) {
                    if monitor.connectionMode == .local {
                        TextField("Hôte de secours", text: $monitor.fallbackHost, prompt: Text("ex. 100.x.y.z (IP Tailscale)"))
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .help("Essayé quand l'adresse principale ne répond pas (VPN type Tailscale recommandé).")
                            // Sans cette marge, le bord du premier champ est rogné.
                            .padding(.top, 6)
                        Text("⚠️ Ne jamais exposer le SolarFlow directement sur Internet : son API locale n'a aucune authentification.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    TextField("Collecteur 24/7", text: $monitor.historyServer, prompt: Text(verbatim: "raspberrypi.local:8897"))
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .help("Collecteur optionnel sur une machine toujours allumée — un Raspberry Pi du réseau local, par exemple (voir Scripts/collector) : l'historique et les courbes du jour restent complets, même quand ce Mac est éteint.")
                        .padding(.top, monitor.connectionMode == .local ? 0 : 6)
                    if !monitor.historyServer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        HStack {
                            SecureField("Jeton du collecteur", text: $collectorTokenDraft,
                                        prompt: Text(monitor.hasCollectorToken ? "Enregistré" : "Facultatif"))
                                .textFieldStyle(.roundedBorder)
                            Button("Enregistrer") {
                                monitor.saveCollectorToken(collectorTokenDraft)
                                collectorTokenDraft = ""
                            }
                            .disabled(collectorTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            if monitor.hasCollectorToken {
                                Button("Effacer", role: .destructive) {
                                    monitor.saveCollectorToken("")
                                }
                            }
                        }
                        .help("Le même jeton que COLLECTOR_TOKEN sur le collecteur, s'il en a un. Il est rangé dans le trousseau du Mac.")
                    }
                    Slider(value: $monitor.pollInterval, in: 2...60, step: 1) {
                        Text("Rafraîchissement")
                    } minimumValueLabel: {
                        Text(verbatim: "2 s")
                    } maximumValueLabel: {
                        Text(verbatim: "60 s")
                    }
                    .help("Toutes les \(Int(monitor.pollInterval)) secondes")
                } label: {
                    LabeledContent("Options avancées") {
                        Text(optionsSummary)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Liaison sûre vers une ligne de la liste (une suppression peut
    /// invalider l'index pendant que SwiftUI relit encore la ligne).
    private func hostBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { monitor.deviceHosts.indices.contains(index) ? monitor.deviceHosts[index] : "" },
            set: { value in
                guard monitor.deviceHosts.indices.contains(index) else { return }
                monitor.deviceHosts[index] = value
            }
        )
    }

    /// Ajoute un hôte découvert : remplit la première ligne vide s'il y en a.
    private func add(host: String) {
        if let empty = monitor.deviceHosts.firstIndex(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            monitor.deviceHosts[empty] = host
        } else {
            monitor.deviceHosts.append(host)
        }
    }

    private func runTest() {
        testing = true
        testResults = [:]
        let hosts = monitor.configuredHosts
        Task {
            for host in hosts {
                let result = await monitor.test(host: host)
                switch result {
                case .success(let state):
                    var parts = [String(localized: "Connecté"),
                                 Format.watts(state.solarInputPower) + " " + String(localized: "solaire")]
                    if let soc = state.electricLevel {
                        parts.append("\(Int(soc)) % " + String(localized: "batterie"))
                    }
                    if let sn = state.serialNumber { parts.append("SN \(sn)") }
                    testResults[host] = (true, parts.joined(separator: " — "))
                case .failure(let error):
                    testResults[host] = (false, error.localizedDescription)
                }
            }
            testing = false
        }
    }
}

// MARK: - Cloud

/// Section Cloud du panneau Connexion : saisie du Cloud Key (trousseau),
/// statut de la session MQTT et choix de l'appareil suivi.
struct CloudSettingsSection: View {
    @EnvironmentObject var monitor: Monitor
    @State private var cloudKey = ""
    @State private var loaded = false
    @State private var testing = false
    @State private var testResult: String?
    @State private var testOK = false

    var body: some View {
        Section("Cloud Zendure") {
            SecureField("Authorization Cloud Key", text: $cloudKey, prompt: Text("Coller le jeton copié depuis l'app Zendure"))
                .textFieldStyle(.roundedBorder)

            HStack {
                Button(testing ? "Test…" : "Tester la clé") { runTest() }
                    .disabled(testing || cloudKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Enregistrer et connecter") {
                    monitor.saveCloudKey(cloudKey)
                }
                .disabled(cloudKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let testResult {
                Label(testResult, systemImage: testOK ? "checkmark.circle" : "xmark.circle")
                    .foregroundStyle(testOK ? .green : .red)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }

            phaseRow

            if monitor.cloudDevices.count > 1 {
                LabeledContent("Appareils", value: monitor.cloudDevices.map(\.displayName).joined(separator: ", "))
            } else if let device = monitor.cloudDevices.first {
                LabeledContent("Appareil", value: device.displayName)
            }

            if monitor.cloudPhase == .notConfigured {
                Text("Clé à copier depuis l'app Zendure (Profil → « Authorization Cloud Key »), avec le compte principal. Conservée dans le trousseau macOS.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            cloudKey = monitor.loadCloudKey() ?? ""
        }
    }

    @ViewBuilder
    private var phaseRow: some View {
        switch monitor.cloudPhase {
        case .notConfigured:
            Label("Aucune clé enregistrée", systemImage: "key.slash")
                .foregroundStyle(.secondary)
                .font(.callout)
        case .fetchingDevices:
            Label("Connexion au compte Zendure…", systemImage: "arrow.triangle.2.circlepath")
                .foregroundStyle(.secondary)
                .font(.callout)
        case .connectingMQTT:
            Label("Connexion au flux temps réel…", systemImage: "arrow.triangle.2.circlepath")
                .foregroundStyle(.secondary)
                .font(.callout)
        case .live:
            Label("Connecté — données en temps réel", systemImage: "checkmark.circle")
                .foregroundStyle(.green)
                .font(.callout)
        case .failed(let message):
            Label(message, systemImage: "xmark.circle")
                .foregroundStyle(.red)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func runTest() {
        testing = true
        testResult = nil
        let token = cloudKey
        Task {
            let result = await monitor.testCloudKey(token)
            switch result {
            case .success(let devices):
                testOK = true
                testResult = String(localized: "Clé valide — \(devices.count) appareil(s) : ")
                    + devices.map(\.displayName).joined(separator: ", ")
            case .failure(let error):
                testOK = false
                testResult = error.localizedDescription
            }
            testing = false
        }
    }
}

// MARK: - Installation

/// Position, champs de panneaux et compteur Smart CT.
private struct InstallationSettingsPane: View {
    @AppStorage("sunLatitude") private var sunLatitude: Double = 0
    @AppStorage("sunLongitude") private var sunLongitude: Double = 0

    var body: some View {
        Form {
            Section("Position") {
                TextField("Latitude", value: $sunLatitude, format: .number.precision(.fractionLength(0...5)))
                TextField("Longitude", value: $sunLongitude, format: .number.precision(.fractionLength(0...5)))
                UseMacLocationButton()
                Text("Sert aux éphémérides de la section Soleil (lever, coucher, élévation) et à la prévision de production. Jamais transmise.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            PanelArraysSection()
            Section("Compteur Smart CT (optionnel)") {
                SmartCTControls()
                Text("Compteur au tableau électrique : mesure le soutirage réseau réel de la maison, affiché dans le schéma de flux. Interrogé en local (le cloud ne relaie pas ses mesures). Le compteur ne répond qu'à un client à la fois : si Home Assistant le lit déjà, choisissez « Via Home Assistant ».")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Notifications

private struct NotificationSettingsPane: View {
    @EnvironmentObject var monitor: Monitor

    var body: some View {
        Form {
            Section("Notifications") {
                Toggle("Alerte batterie faible", isOn: $monitor.lowSocAlertEnabled)
                if monitor.lowSocAlertEnabled {
                    Slider(value: $monitor.lowSocThreshold, in: 5...50, step: 5) {
                        Text("Seuil")
                    } minimumValueLabel: {
                        Text(verbatim: "5 %")
                    } maximumValueLabel: {
                        Text(verbatim: "50 %")
                    }
                    HStack(spacing: 4) {
                        Text("Notification quand la batterie passe sous")
                        Text(verbatim: "\(Int(monitor.lowSocThreshold)) %")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            Section("Notifications optionnelles") {
                Toggle("Batterie pleine", isOn: $monitor.notifyFullBattery)
                Toggle("Tirage réseau alors que le solaire produit", isOn: $monitor.notifyGridDraw)
                Toggle("Record de production battu", isOn: $monitor.notifyDailyRecord)
                Text("Batterie pleine : au plafond de charge configuré. Tirage réseau : > 50 W depuis le réseau avec > 100 W de solaire (au plus une fois par heure). Record : dès que la production du jour dépasse le meilleur jour connu.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Alertes de panne") {
                Toggle("Appareil injoignable", isOn: $monitor.notifyUnreachable)
                if monitor.notifyUnreachable {
                    Slider(value: $monitor.unreachableMinutes, in: 5...60, step: 5) {
                        Text("Délai")
                    } minimumValueLabel: {
                        Text(verbatim: "5 min")
                    } maximumValueLabel: {
                        Text(verbatim: "60 min")
                    }
                    HStack(spacing: 4) {
                        Text("Notification après")
                        Text(verbatim: "\(Int(monitor.unreachableMinutes)) min")
                        Text("sans réponse — l'icône de la barre de menu passe aussi en ⚠️")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Toggle("Production nulle en plein jour", isOn: $monitor.notifyNoProduction)
                Text("Alerte quand le SolarFlow répond mais ne produit ni n'injecte rien pendant 30 min alors que le soleil est à plus de 20° (nécessite la position configurée dans Réglages → Installation) — signe d'un défaut ou d'une batterie pleine sans exutoire.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Avancé

private struct AdvancedSettingsPane: View {
    /// Canal bêta Sparkle, lu à chaque vérification (UpdaterDelegate).
    @AppStorage("betaUpdates") private var betaUpdates = false
    /// Carte Débogage de la section Historique.
    @AppStorage("historyShowDebug") private var showHTTPDebug = false
    @EnvironmentObject private var history: HistoryService
    @State private var showingSignIn = false

    var body: some View {
        Form {
            Section("Mises à jour") {
                Toggle("Recevoir les versions bêta", isOn: $betaUpdates)
                Text("Propose aussi les préversions lors des recherches de mises à jour. Elles peuvent contenir des défauts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Rechercher des mises à jour…") { Updater.checkForUpdates() }
            }
            Section("Compte Zendure (historique)") {
                if let email = history.accountEmail {
                    LabeledContent("Compte") {
                        Text(verbatim: email)
                            .textSelection(.enabled)
                    }
                    if case .failed(let message) = history.phase {
                        Label {
                            Text(verbatim: message)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Déconnecter le compte") { history.forgetCredentials() }
                } else {
                    LabeledContent("Compte") {
                        Text("Aucun compte connecté")
                            .foregroundStyle(.secondary)
                    }
                    Button("Se connecter…") { showingSignIn = true }
                }
                Text("Sert à l'historique quotidien de la section Historique (jusqu'à 365 jours). Identifiants stockés uniquement dans le trousseau macOS.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Afficher le débogage (échanges HTTP)", isOn: $showHTTPDebug)
                Text("Montre les échanges avec l'API de l'app Zendure dans la section Historique (mot de passe masqué).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showingSignIn) {
            ZendureAccountSignInSheet()
                .environmentObject(history)
        }
    }
}
