import Foundation
import os
import ZendureCore

/// Historique local de l'énergie : par jour, les courbes 5 min (`DayCurves`)
/// et la production solaire (Wh), dans
/// `Application Support/ZendureMonitor/energy/YYYY/YYYY-MM.json` — un
/// fichier par mois, versionné (`schemaVersion`), écrit atomiquement.
///
/// Acteur : un mois pèse quelques centaines de Ko de JSON, à réencoder à
/// chaque sauvegarde (60 s) et à décoder par douzaines pour la vue Année.
/// Sur le main thread, ce serait plus lent qu'aujourd'hui (UserDefaults
/// délègue l'écriture disque à cfprefsd) : tout le disque passe donc ici,
/// hors du main thread, et les lecteurs attendent (`await`).
///
/// Règles de sûreté des données :
/// - les écritures **fusionnent** (`DayCurves.merging`, Wh = max) : on ne
///   perd jamais une tranche ou un total déjà enregistré, quel que soit
///   l'ordre d'arrivée ;
/// - un mois n'est réécrit que si son fichier a été lu avec succès ou
///   n'existe pas. Un fichier d'une version plus récente reste intact (lecture
///   et écriture refusées), une erreur d'E/S bloque le mois pour la session,
///   un fichier illisible (JSON invalide) est mis de côté en `.corrupt` —
///   jamais écrasé — avant de repartir d'un mois vide ;
/// - un fichier modifié par un autre processus (build de dev et app installée
///   en même temps) est relu et fusionné avant d'être réécrit.
actor EnergyStore {
    /// Rétention locale : 2 ans (décision du 2026-12-03). Les fichiers de
    /// mois entièrement plus anciens sont supprimés par `prune(now:)`.
    static let retentionDays = 730
    /// Tout changement du format des fichiers DOIT incrémenter cette valeur :
    /// une version antérieure réécrivant un mois perdrait les champs inconnus.
    static let schemaVersion = 1

    /// Un jour enregistré : courbes et/ou production, chacun optionnel (les
    /// jours importés au-delà de 15 jours n'ont que leurs Wh).
    struct DayRecord: Codable, Equatable {
        var curves: DayCurves?
        var solarWh: Double?

        /// Fusion sans perte : tranches les mieux fournies, totaux maximaux.
        func merging(_ other: DayRecord) -> DayRecord {
            var result = self
            switch (curves, other.curves) {
            case let (mine?, theirs?): result.curves = mine.merging(theirs)
            case let (nil, theirs?): result.curves = theirs
            default: break
            }
            switch (solarWh, other.solarWh) {
            case let (mine?, theirs?): result.solarWh = max(mine, theirs)
            case let (nil, theirs?): result.solarWh = theirs
            default: break
            }
            return result
        }
    }

    /// Contenu d'un fichier de mois.
    struct MonthFile: Codable {
        var schemaVersion: Int
        var month: String
        var days: [String: DayRecord]
    }

    /// Clés héritées de UserDefaults, lues sur le main thread (rapide) et
    /// décodées ici.
    struct LegacySnapshot: Sendable {
        var curves: [String: Data] = [:]
        var solarWh: [String: Double] = [:]

        init(curves: [String: Data] = [:], solarWh: [String: Double] = [:]) {
            self.curves = curves
            self.solarWh = solarWh
        }

        init(defaults: UserDefaults) {
            for (key, value) in defaults.dictionaryRepresentation() {
                if key.hasPrefix("dayCurves-"), let data = value as? Data {
                    curves[String(key.dropFirst("dayCurves-".count))] = data
                } else if key.hasPrefix("energyWh-"),
                          let wh = (value as? Double) ?? (value as? NSNumber)?.doubleValue {
                    solarWh[String(key.dropFirst("energyWh-".count))] = wh
                }
            }
        }
    }

    struct ImportReport: Equatable {
        /// Jours lus dans UserDefaults (valides).
        var legacyDays = 0
        /// Jours dont l'enregistrement a changé (0 au second passage).
        var changedDays = 0
        /// Faux si un mois n'a pas pu être écrit (à retenter au lancement suivant).
        var succeeded = true
    }

    private struct Month {
        var days: [String: DayRecord]
        /// Date de modification du fichier lors de la dernière lecture/écriture.
        var modificationDate: Date?
    }

    private struct DayInfo {
        var hasCurves: Bool
        var totals: DayTotals?
        var solarWh: Double?

        init(_ record: DayRecord) {
            hasCurves = record.curves != nil
            totals = record.curves.map(DayTotals.init(curves:))
            solarWh = record.solarWh
        }
    }

    private static let logger = Logger(subsystem: "fr.lauriat.ZendureMonitor", category: "EnergyStore")
    private static let cacheCapacity = 6

    /// nil = magasin désactivé (Application Support introuvable) : ni lecture
    /// ni écriture, les clés UserDefaults restent le filet de sécurité.
    let root: URL?
    private let fileManager = FileManager.default
    /// Mois décodés récemment utilisés (LRU, `cacheCapacity` au plus).
    private var cache: [String: Month] = [:]
    private var recentMonths: [String] = []
    /// Mois intouchables pour la session (version future, erreur d'E/S).
    private var blockedMonths: Set<String> = []
    /// Index de tous les jours stockés (jours avec courbes, totaux, Wh),
    /// construit au premier besoin : la vue Année ne décode aucune courbe.
    private var index: [String: DayInfo]?

    init(root: URL?) {
        self.root = root
        if root == nil {
            Self.logger.error("EnergyStore disabled: no storage directory, history kept in UserDefaults only")
        }
    }

    /// Le stockage réel de l'app — désactivé (jamais un dossier temporaire,
    /// que le système purge) si Application Support est introuvable.
    static func applicationSupport() -> EnergyStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return EnergyStore(root: base?.appendingPathComponent("ZendureMonitor/energy", isDirectory: true))
    }

    // MARK: - Lecture

    func curves(for day: String) -> DayCurves? {
        record(for: day)?.curves
    }

    func solarWh(for day: String) -> Double? {
        record(for: day)?.solarWh
    }

    /// Jours disposant de courbes, du plus ancien au plus récent.
    func curveDays() -> [String] {
        buildIndexIfNeeded().filter(\.value.hasCurves).map(\.key).sorted()
    }

    /// Totaux des jours demandés qui ont des courbes.
    func totals(for days: [String]) -> [String: DayTotals] {
        let index = buildIndexIfNeeded()
        var result: [String: DayTotals] = [:]
        for day in days {
            if let totals = index[day]?.totals { result[day] = totals }
        }
        return result
    }

    // MARK: - Écriture

    /// Enregistre (en fusionnant) les courbes et/ou les Wh d'un jour. Faux si
    /// le mois est bloqué ou si l'écriture a échoué.
    @discardableResult
    func record(day: String, curves: DayCurves?, solarWh: Double?) -> Bool {
        guard root != nil, let monthKey = Self.monthKey(day) else { return false }
        var incoming = DayRecord(curves: curves?.day == day ? curves : nil, solarWh: solarWh)
        if let curves = incoming.curves, !curves.isValid { incoming.curves = nil }
        guard incoming.curves != nil || incoming.solarWh != nil else { return true }
        return apply([day: incoming], toMonth: monthKey).succeeded
    }

    /// Import non destructif des clés UserDefaults `dayCurves-*` et
    /// `energyWh-*` : fusion jour par jour, aucune clé n'est supprimée.
    /// Idempotent : un second passage ne change rien et n'écrit rien.
    func importLegacy(_ legacy: LegacySnapshot) -> ImportReport {
        // Désactivé : échec, pour que le drapeau d'import ne soit pas posé.
        guard root != nil else { return ImportReport(succeeded: false) }
        var byMonth: [String: [String: DayRecord]] = [:]
        let decoder = JSONDecoder()
        for (day, data) in legacy.curves {
            guard let monthKey = Self.monthKey(day),
                  let curves = try? decoder.decode(DayCurves.self, from: data),
                  curves.day == day, curves.isValid else { continue }
            byMonth[monthKey, default: [:]][day, default: DayRecord()].curves = curves
        }
        for (day, wh) in legacy.solarWh where wh.isFinite && wh >= 0 {
            guard let monthKey = Self.monthKey(day) else { continue }
            byMonth[monthKey, default: [:]][day, default: DayRecord()].solarWh = wh
        }
        var report = ImportReport()
        for (monthKey, records) in byMonth.sorted(by: { $0.key < $1.key }) {
            report.legacyDays += records.count
            let result = apply(records, toMonth: monthKey)
            report.changedDays += result.changedDays
            if !result.succeeded { report.succeeded = false }
        }
        Self.logger.info("Legacy import: \(report.legacyDays) days read, \(report.changedDays) days merged into the store, succeeded: \(report.succeeded)")
        return report
    }

    /// Supprime les fichiers des mois entièrement antérieurs à la fenêtre de
    /// rétention. Retourne le nombre de fichiers supprimés.
    ///
    /// Garde-fou contre un saut d'horloge : le mois le plus récent n'est
    /// jamais supprimé, et rien ne l'est si tous les mois stockés sont hors
    /// fenêtre (horloge faussée plutôt que deux ans d'absence).
    @discardableResult
    func prune(now: Date) -> Int {
        guard let cutoff = Calendar.current.date(byAdding: .day, value: -Self.retentionDays, to: now)
        else { return 0 }
        // Un mois dont le dernier jour précède le jour limite est entièrement périmé.
        let cutoffMonth = String(Self.dayFormatter.string(from: cutoff).prefix(7))
        let months = storedMonthKeys()
        guard let newest = months.last else { return 0 }
        guard newest >= cutoffMonth else {
            Self.logger.notice("Retention skipped: every stored month is older than \(Self.retentionDays) days (clock jump?)")
            return 0
        }
        var removed = 0
        for monthKey in months where monthKey < cutoffMonth && monthKey != newest {
            do {
                try fileManager.removeItem(at: fileURL(monthKey))
                removed += 1
            } catch {
                Self.logger.error("Prune failed for \(monthKey, privacy: .public): \(error.localizedDescription, privacy: .public)")
                continue
            }
            cache[monthKey] = nil
            recentMonths.removeAll { $0 == monthKey }
            index = index?.filter { !$0.key.hasPrefix(monthKey) }
        }
        if removed > 0 {
            Self.logger.info("Retention: \(removed) month files older than \(Self.retentionDays) days removed")
        }
        return removed
    }

    // MARK: - Mois

    private func record(for day: String) -> DayRecord? {
        guard let monthKey = Self.monthKey(day) else { return nil }
        return loadMonth(monthKey)?.days[day]
    }

    /// Fusionne `records` dans le mois et l'écrit si quelque chose a changé.
    private func apply(_ records: [String: DayRecord],
                       toMonth monthKey: String) -> (changedDays: Int, succeeded: Bool) {
        guard var month = loadMonth(monthKey) else {
            Self.logger.error("Month \(monthKey, privacy: .public) is blocked: \(records.count) days not stored")
            return (0, false)
        }
        // Un autre processus a pu écrire le fichier depuis notre lecture.
        let url = fileURL(monthKey)
        let onDisk = modificationDate(url)
        let externallyChanged = onDisk != nil && onDisk != month.modificationDate
        if externallyChanged {
            switch readMonth(monthKey) {
            case .loaded(let fresh):
                for (day, record) in fresh.days {
                    month.days[day] = month.days[day].map { $0.merging(record) } ?? record
                }
            case .missing:
                break
            case .blocked:
                return (0, false)
            }
        }
        var changed = 0
        for (day, incoming) in records {
            let merged = month.days[day].map { incoming.merging($0) } ?? incoming
            if merged != month.days[day] {
                month.days[day] = merged
                changed += 1
            }
        }
        guard changed > 0 || externallyChanged else { return (0, true) }

        let file = MonthFile(schemaVersion: Self.schemaVersion, month: monthKey, days: month.days)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(file)
            try fileManager.createDirectory(at: url.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            Self.logger.error("Write failed for \(monthKey, privacy: .public): \(error.localizedDescription, privacy: .public)")
            // Garder la fusion en mémoire : la prochaine écriture du mois la retentera.
            store(month, as: monthKey)
            return (changed, false)
        }
        month.modificationDate = modificationDate(url)
        store(month, as: monthKey)
        if index != nil {
            for (day, record) in month.days { index?[day] = DayInfo(record) }
        }
        return (changed, true)
    }

    private enum ReadResult {
        case loaded(Month)
        case missing
        case blocked
    }

    /// Mois en cache, sinon lu sur disque ; nil si le mois est bloqué.
    private func loadMonth(_ monthKey: String) -> Month? {
        guard root != nil else { return nil }
        if let month = cache[monthKey] {
            touch(monthKey)
            return month
        }
        guard !blockedMonths.contains(monthKey) else { return nil }
        switch readMonth(monthKey) {
        case .loaded(let month):
            store(month, as: monthKey)
            return month
        case .missing:
            let month = Month(days: [:], modificationDate: nil)
            store(month, as: monthKey)
            return month
        case .blocked:
            return nil
        }
    }

    private func readMonth(_ monthKey: String) -> ReadResult {
        let url = fileURL(monthKey)
        guard fileManager.fileExists(atPath: url.path) else { return .missing }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            // Fichier présent mais illisible (droits, disque) : ne jamais
            // l'écraser par un mois partiel.
            Self.logger.error("Read failed for \(monthKey, privacy: .public), month blocked: \(error.localizedDescription, privacy: .public)")
            blockedMonths.insert(monthKey)
            return .blocked
        }
        struct Header: Decodable { let schemaVersion: Int }
        if let header = try? JSONDecoder().decode(Header.self, from: data),
           header.schemaVersion > Self.schemaVersion {
            // Écrit par une version plus récente de l'app : intouchable.
            Self.logger.notice("Month \(monthKey, privacy: .public) has schema \(header.schemaVersion), newer than \(Self.schemaVersion): left untouched")
            blockedMonths.insert(monthKey)
            return .blocked
        }
        do {
            let file = try JSONDecoder().decode(MonthFile.self, from: data)
            return .loaded(Month(days: file.days, modificationDate: modificationDate(url)))
        } catch {
            return quarantine(monthKey, reason: error)
        }
    }

    /// Met un fichier illisible de côté (`YYYY-MM.json.corrupt`, sans écraser
    /// un `.corrupt` existant) : ses octets restent disponibles pour une
    /// récupération manuelle, et le mois repart vide.
    private func quarantine(_ monthKey: String, reason: Error) -> ReadResult {
        let url = fileURL(monthKey)
        var target = url.appendingPathExtension("corrupt")
        var attempt = 1
        while fileManager.fileExists(atPath: target.path) {
            attempt += 1
            target = url.appendingPathExtension("corrupt\(attempt)")
        }
        do {
            try fileManager.moveItem(at: url, to: target)
        } catch {
            Self.logger.error("Quarantine failed for \(monthKey, privacy: .public), month blocked: \(error.localizedDescription, privacy: .public)")
            blockedMonths.insert(monthKey)
            return .blocked
        }
        Self.logger.error("Month \(monthKey, privacy: .public) undecodable (\(String(describing: reason), privacy: .public)), moved to \(target.lastPathComponent, privacy: .public)")
        return .missing
    }

    private func store(_ month: Month, as monthKey: String) {
        cache[monthKey] = month
        touch(monthKey)
        while recentMonths.count > Self.cacheCapacity {
            cache[recentMonths.removeFirst()] = nil
        }
    }

    private func touch(_ monthKey: String) {
        recentMonths.removeAll { $0 == monthKey }
        recentMonths.append(monthKey)
    }

    private func buildIndexIfNeeded() -> [String: DayInfo] {
        if let index { return index }
        var built: [String: DayInfo] = [:]
        for monthKey in storedMonthKeys() {
            guard let month = loadMonth(monthKey) else { continue }
            for (day, record) in month.days { built[day] = DayInfo(record) }
        }
        // Mois en mémoire pas encore écrits (écriture échouée) compris.
        for month in cache.values {
            for (day, record) in month.days { built[day] = DayInfo(record) }
        }
        index = built
        return built
    }

    // MARK: - Fichiers

    /// Mois présents sur disque (`YYYY/YYYY-MM.json`), triés.
    private func storedMonthKeys() -> [String] {
        guard let root, let years = try? fileManager.contentsOfDirectory(atPath: root.path) else { return [] }
        var keys: [String] = []
        for year in years where year.count == 4 && year.allSatisfy(\.isNumber) {
            let files = (try? fileManager.contentsOfDirectory(
                atPath: root.appendingPathComponent(year, isDirectory: true).path)) ?? []
            for file in files where file.hasSuffix(".json") {
                let key = String(file.dropLast(".json".count))
                if Self.isMonthKey(key), key.hasPrefix(year) { keys.append(key) }
            }
        }
        return keys.sorted()
    }

    /// Appelé seulement pour un magasin actif (`loadMonth` et
    /// `storedMonthKeys` filtrent le cas désactivé).
    private func fileURL(_ monthKey: String) -> URL {
        (root ?? URL(fileURLWithPath: "/dev/null")).appendingPathComponent(String(monthKey.prefix(4)), isDirectory: true)
            .appendingPathComponent("\(monthKey).json")
    }

    private func modificationDate(_ url: URL) -> Date? {
        (try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    // MARK: - Clés

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// `yyyy-MM` d'un jour `yyyy-MM-dd` bien formé, nil sinon.
    static func monthKey(_ day: String) -> String? {
        let parts = day.split(separator: "-")
        guard day.count == 10, parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) })
        else { return nil }
        return String(day.prefix(7))
    }

    private static func isMonthKey(_ key: String) -> Bool {
        monthKey(key + "-01") != nil
    }
}
