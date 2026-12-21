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
        XCTAssertEqual(Spoken.power(1820), "1,8 kilowatt")
        XCTAssertEqual(Spoken.power(2400), "2,4 kilowatts")
    }

    func testEnergyAndLevelAreSpelledOut() {
        XCTAssertEqual(Spoken.energy(1), "1 watt-heure")
        XCTAssertEqual(Spoken.energy(350), "350 watt-heures")
        XCTAssertEqual(Spoken.energy(10_520), "10,5 kilowatt-heures")
        XCTAssertEqual(Spoken.level(62.4), "62 %")
        XCTAssertEqual(Spoken.level(nil), "inconnu")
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
        XCTAssertEqual(BatteryHero.spokenValue(nil), "inconnu")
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

    /// Une panne s'annonce une fois, malgré `.loading` et l'âge qui changent à
    /// chaque relevé ; le retour aussi.
    func testAnnouncesEachOutageOnce() {
        var announcer = StatusAnnouncer()
        XCTAssertNil(announcer.announcement(for: .loading))
        XCTAssertNil(announcer.announcement(for: .live))
        XCTAssertEqual(announcer.announcement(for: .stale(seconds: 125)), "Dernière mesure il y a 2 minutes")
        XCTAssertNil(announcer.announcement(for: .stale(seconds: 185)))
        XCTAssertEqual(announcer.announcement(for: .unreachable("Délai dépassé.")),
                       "Collecteur injoignable. Délai dépassé.")
        XCTAssertNil(announcer.announcement(for: .loading))
        XCTAssertNil(announcer.announcement(for: .unreachable("Hors ligne.")))
        XCTAssertEqual(announcer.announcement(for: .live), "Mesures de nouveau en direct")
        XCTAssertNil(announcer.announcement(for: .live))
    }
}
