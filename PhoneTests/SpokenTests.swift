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

    func testPeriodSummaryNamesTheExtremeDays() {
        let rows = DemoData.totals(days: ["2026-12-14", "2026-12-15"])
        let summary = PeriodBars.summary(rows)
        XCTAssertTrue(summary.hasPrefix("Produit : de "), summary)
        XCTAssertTrue(summary.contains("Consommé : de "), summary)
        XCTAssertTrue(summary.contains("lundi 14 décembre"), summary)
        XCTAssertFalse(summary.contains("kWh"), summary)
        XCTAssertEqual(PeriodBars.summary([]), "")
    }

    func testPeriodSummaryOfOneDayGivesItsValueNotARange() {
        var row = DemoData.totals(days: ["2026-12-14"])[0]
        row.solarWh = 3120
        row.homeWh = 7800
        XCTAssertEqual(PeriodBars.summary([row]), """
            Produit : 3,12 kilowatt-heures (lundi 14 décembre). \
            Consommé : 7,8 kilowatt-heures (lundi 14 décembre).
            """)
    }

    /// Une graduation par jour au plus, posée sur un jour mesuré.
    func testTicksFallOnMeasuredDaysWithoutRepeating() {
        func ticks(_ count: Int) -> [String] {
            let days = (1...max(count, 1)).prefix(count).map { String(format: "2026-12-%02d", $0) }
            return PeriodBars.ticks(DemoData.totals(days: Array(days))).map { DayKey.string(from: $0) }
        }
        XCTAssertEqual(ticks(0), [])
        XCTAssertEqual(ticks(1), ["2026-12-01"])
        XCTAssertEqual(ticks(2), ["2026-12-01", "2026-12-02"])
        XCTAssertEqual(ticks(7), ["2026-12-01", "2026-12-03", "2026-12-05", "2026-12-07"])
        XCTAssertEqual(ticks(31), ["2026-12-01", "2026-12-08", "2026-12-15", "2026-12-22", "2026-12-29"])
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
