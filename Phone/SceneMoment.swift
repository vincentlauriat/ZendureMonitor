import Foundation
import Observation
import ZendureCore

/// Ce que montre la scène à un instant : relevé en direct, mesure passée ou
/// projection. Une grandeur inconnue reste nil, jamais un zéro.
struct SceneMoment: Equatable {
    enum Kind { case live, measured, forecast }

    var date: Date
    var kind: Kind
    var solar: Double?
    /// Consommation de la maison ; sans Smart CT, ce que fournissent batterie et solaire.
    var home: Double?
    /// Puissance batterie signée : décharge > 0.
    var battery: Double?
    var level: Double?
    /// Réseau vers la maison, et sortie renvoyée au réseau.
    var grid: Double?
    var export: Double?
    /// Soleil prévu sans usage, injecté ou perdu : une projection ne sait pas lequel.
    var surplus: Double?

    /// En dessous, un flux est du bruit de mesure.
    static let threshold = 15.0

    enum Link: CaseIterable { case solarToHome, solarToBattery, batteryToHome, gridToHome, gridToBattery, homeToGrid }

    /// Qui alimente quoi (W), à partir du bilan de l'instant.
    var flows: [(link: Link, watts: Double)] {
        let sun = max(solar ?? 0, 0), charge = max(-(battery ?? 0), 0), discharge = max(battery ?? 0, 0)
        let stored = min(sun, charge)
        let values: [(Link, Double)] = [
            // Ce que la batterie et le réseau n'ont pas fourni à la maison.
            (.solarToHome, min(sun - stored, home.map { max($0 + max(export ?? 0, 0) - discharge - max(grid ?? 0, 0), 0) } ?? sun)),
            (.solarToBattery, stored),
            // Production inconnue : l'origine de la charge l'est aussi.
            (.gridToBattery, solar == nil ? 0 : charge - stored),
            (.batteryToHome, discharge),
            (.gridToHome, max(grid ?? 0, 0)),
            (.homeToGrid, max(export ?? 0, 0)),
        ]
        return values.filter { $0.1 > Self.threshold }.map { (link: $0.0, watts: $0.1) }
    }

    /// L'essentiel de l'instant en une phrase.
    var headline: String {
        if solar == nil, home == nil, battery == nil, grid == nil { return String(localized: "Pas de mesure") }
        let flows = Dictionary(uniqueKeysWithValues: flows.map { ($0.link, $0.watts) })
        let sun = flows[.solarToBattery] ?? 0, mains = flows[.gridToBattery] ?? 0
        if sun > 0 || mains > 0 {
            return sun >= mains ? String(localized: "Le soleil charge la batterie") : String(localized: "Le réseau charge la batterie")
        }
        if -(battery ?? 0) > Self.threshold { return String(localized: "La batterie se charge") }
        let sources: [(Link, String)] = [
            (.solarToHome, String(localized: "Le soleil alimente la maison")),
            (.batteryToHome, String(localized: "La batterie alimente la maison")),
            (.gridToHome, String(localized: "Le réseau alimente la maison")),
        ]
        return sources.filter { flows[$0.0] != nil }.max { flows[$0.0]! < flows[$1.0]! }?.1
            ?? String(localized: "Tout est calme")
    }
}

extension SceneMoment {
    init(live now: CollectorNow, wholeHome: Bool) {
        self.init(date: Date(timeIntervalSince1970: TimeInterval(now.ts)), kind: .live, solar: now.solar, home: now.home,
                  battery: now.battery, level: now.soc, grid: wholeHome ? now.gridToHome : nil,
                  export: wholeHome ? now.exportToGrid : nil)
    }

    /// Tranche mesurée d'aujourd'hui ; nil là où rien n'a été relevé.
    static func measured(_ day: MeasuredDay, minute: Int, wholeHome: Bool) -> SceneMoment? {
        let bucket = minute / DayCurves.bucketMinutes
        let curves = day.curves
        guard curves.isValid, (0..<DayCurves.bucketCount).contains(bucket), let midnight = DayKey.date(from: curves.day),
              let date = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: midnight)
        else { return nil }
        let moment = SceneMoment(
            date: date, kind: .measured,
            solar: day.hidden.contains(.solar) ? nil : curves.solar.means[bucket],
            home: day.hidden.contains(.supplied) ? nil : curves.home.means[bucket],
            battery: day.hidden.contains(.battery) ? nil : curves.battery.means[bucket],
            level: curves.soc.means[bucket], grid: wholeHome ? curves.grid.means[bucket] : nil)
        return moment.solar == nil && moment.home == nil && moment.level == nil ? nil : moment
    }

    /// Projection à une date, entre deux quarts d'heure ; bornée à ce qui est simulé.
    static func projected(_ outcome: Outcome, at date: Date) -> SceneMoment? {
        let steps = outcome.steps, levels = outcome.storage.levels
        guard let first = steps.first, levels.count == steps.count + 1 else { return nil }
        let position = min(max(date.timeIntervalSince(first.date) / 900, 0), Double(steps.count))
        let index = min(Int(position), steps.count - 1)
        let next = min(index + 1, steps.count - 1)
        let part = position - Double(index)
        func between(_ value: (EnergyForecast.Step) -> Double) -> Double {
            value(steps[index]) + (value(steps[next]) - value(steps[index])) * part
        }
        return SceneMoment(date: first.date.addingTimeInterval(position * 900), kind: .forecast,
                           solar: between(\.solarWatts), home: between(\.homeWatts), battery: between(\.batteryWatts),
                           level: levels[index].value + (levels[index + 1].value - levels[index].value) * part,
                           grid: between(\.gridWatts), surplus: between(\.surplusWatts))
    }
}

/// Heure choisie sur la courbe, commune au graphique et à la scène ; nil = maintenant.
/// Lue par les seules vues qui la montrent : la faire défiler ne redessine pas la courbe.
@MainActor
@Observable
final class SceneCursor {
    var date: Date?
    private(set) var isPlaying = false
    private var playback: Task<Void, Never>?

    /// Le doigt sur la courbe : la lecture s'arrête, l'heure reste affichée après le geste.
    func pick(_ date: Date) {
        stop()
        self.date = date
    }

    func reset() {
        stop()
        date = nil
    }

    /// L'écran s'en va : une lecture interrompue ne laisse pas une heure au hasard.
    func leave() {
        if isPlaying { reset() }
    }

    func stop() {
        playback?.cancel()
        playback = nil
        isPlaying = false
    }

    /// Déroule `range` d'un trait, puis revient à maintenant.
    func play(_ range: ClosedRange<Date>, seconds: Double) {
        stop()
        isPlaying = true
        let length = range.upperBound.timeIntervalSince(range.lowerBound)
        playback = Task { [weak self] in
            let began = ContinuousClock.now
            while !Task.isCancelled {
                let elapsed = (ContinuousClock.now - began) / .seconds(1)
                guard elapsed < seconds else { break }
                self?.date = range.lowerBound.addingTimeInterval(length * elapsed / seconds)
                try? await Task.sleep(for: .milliseconds(33))
            }
            guard !Task.isCancelled else { return }
            self?.reset()
        }
    }
}

/// Position du soleil dans le décor.
struct SceneSun: Equatable {
    /// 0 au lever, 1 au coucher ; nil la nuit.
    var progress: Double?
    /// 0 en pleine nuit, 1 en plein jour.
    var daylight: Double
    /// Lueur du lever et du coucher (0…1).
    var glow: Double

    /// Sans position connue (compte Zendure, installation non publiée), un
    /// lever et un coucher plausibles pour le fuseau : c'est un décor.
    /// Des panneaux qui produisent disent qu'il fait jour, quoi que donne ce calcul.
    init(at date: Date, latitude: Double?, longitude: Double?, solar: Double? = nil) {
        let zone = Double(TimeZone.current.secondsFromGMT(for: date) - Int(TimeZone.current.daylightSavingTimeOffset(for: date)))
        let sun = SunCalc.compute(at: date, latitude: latitude ?? 46, longitude: longitude ?? zone / 240)
        if let rise = sun.sunrise, let set = sun.sunset, date > rise, date < set {
            progress = date.timeIntervalSince(rise) / set.timeIntervalSince(rise)
        } else if sun.elevation > 0 {
            progress = 0.5
        }
        daylight = min(max((sun.elevation + 6) / 14, 0), 1)
        glow = max(0, 1 - abs(sun.elevation - 1) / 9)
        if progress == nil, (solar ?? 0) > SceneMoment.threshold {
            progress = date < sun.solarNoon ? 0.06 : 0.94
            daylight = max(daylight, 0.6)
        }
    }
}
