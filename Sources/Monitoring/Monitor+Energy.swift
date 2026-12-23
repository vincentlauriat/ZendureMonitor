import Foundation
import ZendureCore

/// Énergie du jour, courbes et historique local.
extension Monitor {
    // MARK: - CSV export

    /// CSV of every stored day (up to 90), oldest first: `date,wh`.
    func historyCSV() -> String {
        EnergyCSV.daily(collectDailyEnergy().map { ($0.day, $0.wh) })
    }

    // MARK: - Daily energy

    func accumulateEnergy(_ state: DeviceState) {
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
    func collectDailyEnergy() -> [DayEnergy] {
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
    func reloadDailyEnergy() {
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

    // MARK: - Statistiques

    /// Production d'hier (Wh), si connue.
    var yesterdayWh: Double? {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now()) else { return nil }
        let wh = defaults.double(forKey: "energyWh-\(Self.dayKey(yesterday))")
        return wh > 0 ? wh : nil
    }

    // MARK: - Courbes du jour

    static func legacyDayCurves(_ day: String,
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
    func importLegacyEnergy(_ legacy: EnergyStore.LegacySnapshot) {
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

    /// Purge les clés auxiliaires par jour sorties de l'historique.
    func pruneAuxKeys() {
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
}
