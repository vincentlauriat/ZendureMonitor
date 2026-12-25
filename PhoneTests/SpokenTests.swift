import XCTest
import ZendureCore
@testable import ZendureMonitorPhone

/// Textes dits par VoiceOver : unités en toutes lettres, résumés de
/// graphiques, annonces de panne.
@MainActor
final class SpokenTests: XCTestCase {
    func testPowerIsSpelledOut() {
        XCTAssertEqual(Spoken.power(0), "0 watt")
        XCTAssertEqual(Spoken.power(349.6), "350 watts")
        XCTAssertEqual(Spoken.power(999.7), "1 kilowatt")
        XCTAssertEqual(Spoken.power(1820), "1,82 kilowatt")
        XCTAssertEqual(Spoken.power(2400), "2,4 kilowatts")
        // Une décimale dans le widget, comme ses valeurs affichées.
        XCTAssertEqual(Spoken.power(1820, digits: 1), "1,8 kilowatt")
        XCTAssertEqual(Spoken.power(-0.3), "0 watt")
    }

    func testEnergyAndLevelAreSpelledOut() {
        XCTAssertEqual(Spoken.energy(1), "1 watt-heure")
        XCTAssertEqual(Spoken.energy(350), "350 watt-heures")
        XCTAssertEqual(Spoken.energy(10_520), "10,52 kilowatt-heures")
        XCTAssertEqual(Spoken.level(62.4), "62 %")
        XCTAssertEqual(Spoken.level(nil), "niveau inconnu")
        XCTAssertEqual(Spoken.minutes(5), "5 minutes")
    }

    func testBatteryValueSaysLevelAndDirection() {
        var now = DemoData.now
        now.soc = 62
        now.battery = -1200
        now.packs = 4
        XCTAssertEqual(BatteryHero.spokenValue(now), "62 %, Charge 1,2 kilowatt, 4 packs")
        now.battery = 450
        XCTAssertEqual(BatteryHero.spokenValue(now), "62 %, Décharge 450 watts, 4 packs")
        now.packs = 1
        XCTAssertEqual(BatteryHero.spokenValue(now), "62 %, Décharge 450 watts, 1 pack")
        XCTAssertEqual(BatteryHero.spokenValue(nil), "niveau inconnu")
    }

    func testDayChartSummaryGivesRangePeakAndLastValue() {
        var curves = DayCurves(day: "2026-12-21")
        for (minute, solar) in [(0, 0.0), (13 * 60 + 5, 1800), (16 * 60 + 40, 450)] {
            curves.ingest(.init(solar: solar, home: 300, battery: 0),
                          at: Date(timeIntervalSince1970: Double(minute) * 60), minuteOfDay: minute, maxDt: 600)
        }
        XCTAssertEqual(DayChart.summary(curves), """
            Solaire : de 0 watt à 1,8 kilowatt, maximum à 13:05, dernière valeur 450 watts. \
            Maison : de 300 watts à 300 watts, maximum à 00:00, dernière valeur 300 watts.
            """)
        XCTAssertEqual(DayChart.summary(DayCurves(day: "2026-12-21")), "")
    }

    func testProjectionSummaryGivesExtremes() {
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 18))!
        func point(_ hours: Double, _ value: Double) -> ChartPoint {
            ChartPoint(date: start.addingTimeInterval(hours * 3600), value: value)
        }
        XCTAssertEqual(ProjectionChart.summary(levels: [point(0, 62), point(10, 10), point(20, 95), point(24, 40)],
                                               start: start),
                       "Au départ 62 %, minimum 10 % à 04:00 demain, maximum 95 % à 14:00 demain, à la fin 40 %.")
        XCTAssertEqual(ProjectionChart.summary(levels: [], start: start), "")
    }

    private let produced = PeriodBarChart.Series(name: "Produit") { $0.solarWh.map { $0 / 1000 } }

    private func weekBars(_ rows: [DayTotals]) -> [PeriodBar] {
        PeriodCalendar.bars(.week, containing: DayKey.date(from: "2026-12-14")!,
                            totals: Dictionary(uniqueKeysWithValues: rows.map { ($0.day, $0) }))
    }

    func testPeriodSummaryNamesTheExtremeDays() {
        var rows = DemoData.totals(days: ["2026-12-14", "2026-12-15"])
        rows[0].solarWh = 3120
        rows[1].solarWh = 7800
        XCTAssertEqual(PeriodBarChart.summary(kind: .week, bars: weekBars(rows), series: [produced], unit: .kilowattHours),
                       "Produit : de 3,12 kilowatt-heures (lundi 14 décembre) à 7,8 kilowatt-heures (mardi 15 décembre).")
        XCTAssertEqual(PeriodBarChart.summary(kind: .week, bars: weekBars([]), series: [produced], unit: .kilowattHours), "")
    }

    func testPeriodSummaryNamesPartialDays() {
        let day = DayTotals(day: "2026-12-14", solarWh: 1000, homeWh: 2000, chargedWh: 0, dischargedWh: 0,
                            gridToHomeWh: 0, homeSlots: 100, gridSamples: 0)
        let bars = PeriodCalendar.bars(.week, containing: DayKey.date(from: "2026-12-14")!, totals: [day.day: day])
        XCTAssertTrue(PeriodBarChart.summary(kind: .week, bars: bars, series: [.init(name: "Produit") { $0.solarWh.map { $0 / 1000 } }],
                                             unit: .kilowattHours).contains("lundi 14 décembre, mesuré en partie"))
    }

    func testPeriodSummaryOfOneDayGivesItsValueNotARange() {
        var row = DemoData.totals(days: ["2026-12-14"])[0]
        row.dischargedWh = 3120
        // Tracée sous zéro, dite sans signe : la série dit déjà « Déchargé ».
        let discharged = PeriodBarChart.Series(name: "Déchargé") { $0.dischargedWh.map { -$0 / 1000 } }
        XCTAssertEqual(PeriodBarChart.summary(kind: .week, bars: weekBars([row]), series: [discharged], unit: .kilowattHours),
                       "Déchargé : 3,12 kilowatt-heures (lundi 14 décembre).")
    }

    func testDayCurveSummaries() {
        var values = [Double?](repeating: nil, count: DayCurves.bucketCount)
        XCTAssertEqual(DayCurveChart.summary(values, unit: .kilowatts), "Aucune mesure")
        values[0] = -0.4
        values[157] = 1.8
        XCTAssertEqual(DayCurveChart.summary(values, unit: .kilowatts, signed: true),
                       "charge maximale 1,8 kilowatt à 13:05, décharge maximale 400 watts à 00:00")
        values[0] = 0
        values[200] = 0.45
        XCTAssertEqual(DayCurveChart.summary(values, unit: .kilowatts),
                       "de 0 watt à 1,8 kilowatt, maximum à 13:05, dernière valeur 450 watts")
    }

    func testChartDescriptorSpeaksValuesWithGivenFormatter() {
        func spoken(_ formatter: ((Double) -> String)?) -> String? {
            ChartDescriptor(title: "", xTitle: "", unit: "kWh",
                            series: [.init(name: "", points: [("lundi", 1.82)])], spokenValue: formatter)
                .makeChartDescriptor().yAxis?.valueDescriptionProvider(1.82)
        }
        // Sans formateur (Mac) : une décimale et l'unité, comme avant.
        XCTAssertEqual(spoken(nil), "\(1.82.formatted(.number.precision(.fractionLength(0...1)))) kWh")
        XCTAssertEqual(spoken { Spoken.energy($0 * 1000) }, "1,82 kilowatt-heure")
    }

    /// Une panne qui dure s'annonce une fois, malgré `.loading` et l'âge qui
    /// changent à chaque relevé ; le retour aussi.
    func testAnnouncesEachLastingOutageOnce() {
        var announcer = StatusAnnouncer()
        XCTAssertNil(announcer.update(.loading))
        XCTAssertNil(announcer.update(.live))
        XCTAssertFalse(announcer.isWaiting)
        XCTAssertNil(announcer.update(.stale(seconds: 65)))
        XCTAssertTrue(announcer.isWaiting)
        XCTAssertNil(announcer.update(.loading))
        XCTAssertTrue(announcer.isWaiting)
        XCTAssertNil(announcer.update(.stale(seconds: 125)))
        // Dernier état connu, pas celui du début de la panne.
        XCTAssertEqual(announcer.outageAnnouncement(), "Dernière mesure il y a 2 minutes")
        XCTAssertFalse(announcer.isWaiting)
        XCTAssertNil(announcer.outageAnnouncement())
        XCTAssertNil(announcer.update(.stale(seconds: 185)))
        XCTAssertFalse(announcer.isWaiting)
        // Une autre panne, qui dure à son tour.
        XCTAssertNil(announcer.update(.unreachable("Délai dépassé.")))
        XCTAssertEqual(announcer.outageAnnouncement(), "Collecteur injoignable. Délai dépassé.")
        XCTAssertNil(announcer.update(.unreachable("Hors ligne.")))
        XCTAssertFalse(announcer.isWaiting)
        XCTAssertEqual(announcer.update(.live), "Mesures de nouveau en direct")
        XCTAssertNil(announcer.update(.live))
    }

    /// Un relevé manqué ne dit rien, ni à la coupure ni au retour.
    func testBriefOutageIsSilent() {
        var announcer = StatusAnnouncer()
        XCTAssertNil(announcer.update(.unreachable("Délai dépassé.")))
        XCTAssertTrue(announcer.isWaiting)
        XCTAssertNil(announcer.update(.live))
        XCTAssertFalse(announcer.isWaiting)
        XCTAssertNil(announcer.outageAnnouncement())
    }
}
