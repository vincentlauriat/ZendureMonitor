import SwiftUI
import ZendureCore

/// Feuille « Ajuster les limites… » (écran Appareils) : pilotage de la
/// batterie par `POST /properties/write`. ⚠️ Ces commandes pilotent réellement
/// la batterie. Mêmes garde-fous que l'ancien onglet Réglages → Contrôle :
/// un bouton Appliquer par propriété, une confirmation par cas à risque
/// (règles dans `LimitChange`, figées par LimitControlTests), écritures
/// séquentielles, 2 s d'anti double-envoi, lecture seule en mode Cloud.
/// Nouveau : un journal daté de chaque écriture, avec « Rétablir les valeurs
/// précédentes » qui repasse par les mêmes confirmations et le même chemin.
struct AdjustLimitsSheet: View {
    @EnvironmentObject var monitor: Monitor
    @Environment(\.dismiss) private var dismiss
    @State private var values = LimitControlValues()
    @State private var seeded = false
    @State private var sending = false
    @State private var status: String?
    @State private var statusOK = false
    /// Commande en attente de confirmation.
    @State private var pending: PendingWrite?
    @State private var confirmZero = false
    @State private var confirmFeedIn = false
    @State private var confirmReserve = false
    /// Cible : un appareil précis, ou tous (`LimitTarget.all`) — jamais l'agrégat.
    @State private var targetID: String?
    private let log = ControlLog.app
    @State private var logEntries: [ControlLogEntry] = []

    private struct PendingWrite {
        var change: LimitChange
        var deviceIDs: [String]
        var isRestore: Bool
    }

    /// Le mode Cloud est en lecture seule (writeProperties le refuse aussi).
    private var readOnly: Bool { monitor.connectionMode == .cloud }

    /// Appareils pilotables : ont répondu, avec un SN et un hôte connus.
    private var controllable: [DeviceReading] {
        monitor.devices.filter { $0.state?.serialNumber != nil && $0.host != nil }
    }

    /// Appareils visés par la prochaine commande.
    private var targets: [DeviceReading] {
        let ids = LimitTarget.resolve(controllable: controllable.map(\.id), selection: targetID)
        return controllable.filter { ids.contains($0.id) }
    }

    /// Appareils dont on montre les valeurs actuelles : les cibles en local,
    /// tous ceux qui répondent en Cloud (aucun n'y est pilotable).
    private var shownDevices: [DeviceReading] {
        readOnly ? monitor.devices.filter { $0.state != nil } : targets
    }

    private var controlsDisabled: Bool { readOnly || sending || targets.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                headerSection
                reserveSection
                modeSection
                if let status {
                    Label(status, systemImage: statusOK ? "checkmark.circle" : "xmark.circle")
                        .foregroundStyle(statusOK ? .green : .red)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                logSection
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                // Pas de fermeture pendant une série : rouvrir la feuille
                // remettrait l'anti double-envoi à zéro et masquerait l'échec.
                Button("Terminé") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(sending)
            }
            .padding(12)
        }
        .frame(minWidth: 540, idealWidth: 580, minHeight: 560, idealHeight: 720)
        .interactiveDismissDisabled(sending)
        .onAppear {
            seedFromDevice()
            logEntries = log.entries
        }
        .alert("Mettre la limite à 0 W ?", isPresented: $confirmZero) {
            Button("Confirmer 0 W", role: .destructive) { confirmPending() }
            Button("Annuler", role: .cancel) { pending = nil }
        } message: {
            Text("Une limite à 0 W coupe complètement ce flux sur la batterie.")
        }
        .alert("Recharger depuis le réseau ?", isPresented: $confirmReserve) {
            Button("Appliquer quand même", role: .destructive) { confirmPending() }
            Button("Annuler", role: .cancel) { pending = nil }
        } message: {
            Text("Au moins un appareil est sous cette réserve : il va se recharger immédiatement DEPUIS LE RÉSEAU pour l'atteindre, à pleine puissance (environ 2,4 kW par SolarFlow). Pour l'éviter, appliquez la réserve quand la batterie est au-dessus.")
        }
        .alert("Autoriser l'injection sur le réseau ?", isPresented: $confirmFeedIn) {
            Button("Autoriser") { confirmPending() }
            Button("Annuler", role: .cancel) { pending = nil }
        } message: {
            Text("Batterie pleine, le surplus partira sur le réseau public. En France, injecter suppose une convention d'autoconsommation avec Enedis (CACSI), et un contrat d'achat pour être rémunéré.")
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var headerSection: some View {
        Section {
            if readOnly {
                Label {
                    Text("Le contrôle n'est disponible qu'en mode API locale — le mode Cloud est en lecture seule.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lock")
                }
                .foregroundStyle(.secondary)
            } else {
                Label {
                    Text("Ces commandes pilotent réellement la batterie (POST /properties/write).")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }

            if !readOnly && controllable.count > 1 {
                Picker("Appareil", selection: $targetID) {
                    Text("Choisir…").tag(String?.none)
                    Text("Tous les appareils").tag(String?.some(LimitTarget.all))
                    ForEach(Array(controllable.enumerated()), id: \.element.id) { index, device in
                        Text(verbatim: "SolarFlow \(index + 1) — \(device.name)").tag(String?.some(device.id))
                    }
                }
                .onChange(of: targetID) { seeded = false; seedFromDevice() }
            }
            if !readOnly && controllable.isEmpty {
                Text("Aucun appareil pilotable pour l'instant : il doit répondre en local, avec son numéro de série.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(shownDevices) { device in
                if let state = device.state {
                    Text(currentSummary(device: device, state: state))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var reserveSection: some View {
        Section("Réserve, charge et injection") {
            VStack(alignment: .leading) {
                Slider(value: $values.reserve, in: 0...50, step: 5) {
                    Text("Réserve")
                }
                HStack {
                    Text("La batterie ne descend pas sous \(Int(values.reserve)) %")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button("Appliquer la réserve") { send(.reserve(percent: values.reserve)) }
                        .disabled(controlsDisabled)
                }
            }

            VStack(alignment: .leading) {
                Slider(value: $values.chargeMax, in: 70...100, step: 5) {
                    Text("Charge maximale")
                }
                HStack {
                    Text("Charge jusqu'à \(Int(values.chargeMax)) %")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button("Appliquer la charge maximale") { send(.chargeMax(percent: values.chargeMax)) }
                        .disabled(controlsDisabled)
                }
            }

            Picker("Injection du surplus", selection: $values.feedIn) {
                Text("Autorisée — le surplus part sur le réseau").tag(1)
                Text("Interdite — production bridée batterie pleine").tag(2)
            }
            HStack {
                Spacer()
                Button("Appliquer l'injection") { send(.feedIn(values.feedIn)) }
                    .disabled(controlsDisabled)
            }

            Text("Valeurs envoyées par l'API locale. En smartMode (cas courant), l'appareil ne les écrit pas en mémoire permanente : elles sont perdues à son redémarrage. Pour un réglage durable, faites-le aussi dans l'app Zendure.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Sans appareil choisi, les curseurs montrent les valeurs du premier :
        // on les fige pour qu'un réglage ne soit pas effacé au choix suivant.
        .disabled(readOnly || targets.isEmpty)
    }

    private var modeSection: some View {
        Section("Mode et puissances") {
            Picker("Mode AC", selection: $values.acMode) {
                Text("Charge (depuis le secteur)").tag(1)
                Text("Décharge (vers la maison)").tag(2)
            }
            HStack {
                Spacer()
                Button("Appliquer le mode") { send(.acMode(values.acMode)) }
                    .disabled(controlsDisabled)
            }

            VStack(alignment: .leading) {
                Slider(value: $values.outputLimit, in: 0...2400, step: 50) {
                    Text("Limite de sortie")
                }
                HStack {
                    Text(verbatim: "\(Int(values.outputLimit)) W").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button("Appliquer la limite de sortie") { send(.outputLimit(watts: values.outputLimit)) }
                        .disabled(controlsDisabled)
                }
            }

            VStack(alignment: .leading) {
                Slider(value: $values.inputLimit, in: 0...2400, step: 100) {
                    Text("Limite de charge")
                }
                HStack {
                    Text(verbatim: "\(Int(values.inputLimit)) W").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button("Appliquer la limite de charge") { send(.inputLimit(watts: values.inputLimit)) }
                        .disabled(controlsDisabled)
                }
            }
            Text("Avec un Smart CT, la régulation Zendure ajuste elle-même la limite de sortie en continu : une valeur imposée ici risque d'être écrasée en quelques secondes.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Sans appareil choisi, les curseurs montrent les valeurs du premier :
        // on les fige pour qu'un réglage ne soit pas effacé au choix suivant.
        .disabled(readOnly || targets.isEmpty)
    }

    @ViewBuilder
    private var logSection: some View {
        Section("Journal des écritures") {
            if logEntries.isEmpty {
                Text("Aucune écriture enregistrée.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(logEntries.reversed()) { entry in
                    logRow(entry)
                }
            }
        }
    }

    private func logRow(_ entry: ControlLogEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: resultSymbol(entry.result))
                .foregroundStyle(entry.result == .succeeded ? Color.green : (entry.result == .failed ? .red : .secondary))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(propertyLabel(entry.property))
                        .font(.callout.weight(.medium))
                    Text(verbatim: "\(entry.from.map { valueText($0, entry.property) } ?? "?") → \(valueText(entry.to, entry.property))")
                        .font(.callout.monospacedDigit())
                    if entry.isRestore {
                        Text("(rétablissement)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(verbatim: "\(entry.date.formatted(date: .abbreviated, time: .standard)) · \(entry.deviceName) · \(resultText(entry))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let restore = entry.restoreChange {
                Button("Rétablir les valeurs précédentes") {
                    send(restore, to: [entry.deviceID], isRestore: true)
                }
                .controlSize(.small)
                .disabled(readOnly || sending || !controllable.contains { $0.id == entry.deviceID })
                .help(Text("Renvoie la valeur précédente à cet appareil, avec les mêmes confirmations."))
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Textes

    /// « SolarFlow 2 : réserve 10 % · charge max 100 % · injection interdite · … »
    private func currentSummary(device: DeviceReading, state: DeviceState) -> String {
        let list = readOnly ? shownDevices : controllable
        let index = (list.firstIndex { $0.id == device.id } ?? 0) + 1
        var parts: [String] = []
        if let socMin = state.socMin { parts.append(String(localized: "réserve \(Int(socMin)) %")) }
        if let socMax = state.socMax { parts.append(String(localized: "charge max \(Int(socMax)) %")) }
        if let allowed = state.feedInAllowed {
            parts.append(allowed ? String(localized: "injection autorisée") : String(localized: "injection interdite"))
        }
        if let mode = state.acMode { parts.append(valueText(mode, .acMode)) }
        if let output = state.outputLimit { parts.append(String(localized: "sortie \(Format.watts(output))")) }
        if let input = state.inputLimit { parts.append(String(localized: "charge \(Format.watts(input))")) }
        let prefix = list.count > 1 ? "SolarFlow \(index) : " : ""
        return prefix + (parts.isEmpty ? "—" : parts.joined(separator: " · "))
    }

    private func propertyLabel(_ property: LimitProperty) -> LocalizedStringKey {
        switch property {
        case .minSoc: "Réserve"
        case .socSet: "Charge maximale"
        case .gridReverse: "Injection du surplus"
        case .acMode: "Mode AC"
        case .outputLimit: "Limite de sortie"
        case .inputLimit: "Limite de charge"
        }
    }

    private func valueText(_ value: Int, _ property: LimitProperty) -> String {
        switch property {
        case .minSoc, .socSet:
            let percent = Double(value) / 10
            return percent == percent.rounded()
                ? "\(Int(percent)) %"
                : percent.formatted(.number.precision(.fractionLength(1))) + " %"
        case .gridReverse:
            switch value {
            case 1: return String(localized: "autorisée")
            case 2: return String(localized: "interdite")
            default: return String(localized: "désactivée")
            }
        case .acMode:
            return value == 1 ? String(localized: "Charge (depuis le secteur)")
                              : String(localized: "Décharge (vers la maison)")
        case .outputLimit, .inputLimit:
            return Format.watts(Double(value))
        }
    }

    private func resultSymbol(_ result: ControlLogEntry.Result) -> String {
        switch result {
        case .succeeded: "checkmark.circle"
        case .failed: "xmark.circle"
        case .notAttempted: "minus.circle"
        }
    }

    private func resultText(_ entry: ControlLogEntry) -> String {
        switch entry.result {
        case .succeeded: return String(localized: "envoyée")
        case .failed: return String(localized: "échec") + (entry.message.map { " — \($0)" } ?? "")
        case .notAttempted: return String(localized: "non envoyée (échec précédent)")
        }
    }

    // MARK: - Écriture

    /// Pré-remplit les contrôles avec les valeurs actuelles du premier appareil visé.
    private func seedFromDevice() {
        let sourceID = readOnly
            ? shownDevices.first?.id
            : LimitTarget.seedSource(controllable: controllable.map(\.id), selection: targetID)
        guard !seeded, let state = monitor.devices.first(where: { $0.id == sourceID })?.state else { return }
        seeded = true
        values.seed(from: state.limitSnapshot)
    }

    private func confirmPending() {
        guard let write = pending else { return }
        perform(write)
        pending = nil
    }

    /// Apply (ou Rétablir) : confirmation d'abord si la règle l'exige.
    private func send(_ change: LimitChange, to deviceIDs: [String]? = nil, isRestore: Bool = false) {
        guard !readOnly else { return }
        let write = PendingWrite(change: change, deviceIDs: deviceIDs ?? targets.map(\.id), isRestore: isRestore)
        let levels = controllable.filter { write.deviceIDs.contains($0.id) }.map { $0.state?.electricLevel }
        switch change.confirmation(targetLevels: levels) {
        case .none:
            perform(write)
        case .reserveChargesFromGrid:
            pending = write
            confirmReserve = true
        case .enableFeedIn:
            pending = write
            confirmFeedIn = true
        case .zeroLimit:
            pending = write
            confirmZero = true
        }
    }

    /// Envoie la commande à chaque appareil visé, l'un après l'autre ; le
    /// premier échec interrompt la série et dit où elle s'est arrêtée. Chaque
    /// appareil visé laisse une ligne au journal (valeur d'avant lue AVANT la
    /// série : chaque écriture rafraîchit les relevés).
    private func perform(_ write: PendingWrite) {
        let devices = controllable.filter { write.deviceIDs.contains($0.id) }
        let ids = devices.map(\.id)
        guard !ids.isEmpty else { return }
        let change = write.change
        let before = devices.map { (id: $0.id, name: $0.name, from: $0.state?.limitSnapshot.wireValue(change.property)) }
        sending = true
        status = nil
        Task {
            let outcome = await LimitWriter.run(ids: ids) { id in
                try await monitor.writeProperties(change.payload, to: id)
            }
            log.append(ControlLogEntry.entries(for: change, targets: before, done: outcome.done,
                                               failureMessage: outcome.failure?.error.localizedDescription,
                                               date: Date(), isRestore: write.isRestore))
            logEntries = log.entries
            if let failure = outcome.failure {
                statusOK = false
                status = ids.count > 1
                    ? String(localized: "Échec après \(outcome.done)/\(ids.count) appareil(s) : \(failure.error.localizedDescription)")
                    : failure.error.localizedDescription
            } else {
                statusOK = true
                status = ids.count > 1
                    ? String(localized: "Commande envoyée aux \(ids.count) appareils.")
                    : String(localized: "Commande envoyée.")
            }
            // Anti double-envoi : les boutons restent inactifs 2 s après la réponse.
            try? await Task.sleep(for: LimitWriter.resendGuard)
            sending = false
        }
    }
}

extension ControlLog {
    /// Journal de l'app, chargé une seule fois (static let paresseux) : jamais
    /// de lecture disque à la reconstruction des vues.
    static let app = ControlLog.applicationSupport()
}
