import Foundation
import ZendureCore

/// Alertes : pannes par appareil, batterie faible ou pleine, notifications optionnelles.
extension Monitor {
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
    func checkDeviceOutages(_ readings: [DeviceReading], partial: Bool) {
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

    // MARK: - Alertes batterie (par appareil)

    /// Faible / pleine jugées sur chaque SolarFlow, pas sur la moyenne : un
    /// appareil vide à côté d'un plein (moyenne 55 %) doit quand même alerter.
    /// Avec un seul appareil, textes et identifiants restent ceux d'avant.
    func checkBatteryAlerts(_ readings: [DeviceReading]) {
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

    func checkExtraNotifications(_ state: DeviceState) {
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

    func notify(id: String, title: String, body: String) {
        notifier.add(identifier: id, title: title, body: body)
    }
}
