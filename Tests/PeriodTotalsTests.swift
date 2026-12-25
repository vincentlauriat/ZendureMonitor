import XCTest
import ZendureCore

final class PeriodTotalsTests: XCTestCase {

    private func date(_ key: String) -> Date { PeriodCalendar.date(fromDayKey: key)! }

    private func totals(_ day: String, home: Double = 1000, solar: Double = 500,
                        charged: Double = 200, discharged: Double = 300,
                        grid: Double = 50, gridSamples: Int = 10,
                        homeSlots: Int = 288) -> DayTotals {
        DayTotals(day: day, solarWh: solar, homeWh: home, chargedWh: charged,
                  dischargedWh: discharged, gridToHomeWh: grid,
                  homeSlots: homeSlots, gridSamples: gridSamples)
    }

    func testRateNeedsTheMeterHalfOfTheMeasuredTime() {
        func day(matched: Int?) -> DayTotals {
            DayTotals(day: "2026-12-22", solarWh: 0, homeWh: 1000, chargedWh: 0, dischargedWh: 0,
                      gridToHomeWh: 0, homeSlots: 151, gridSamples: 1, matchedHomeWh: 400,
                      matchedGridWh: 100, matchedSlots: matched)
        }
        for missing in [nil, 0, 75] {
            XCTAssertTrue(day(matched: missing).lacksMeterSamples)
            XCTAssertNil(day(matched: missing).selfSufficiency)
        }
        XCTAssertFalse(day(matched: 76).lacksMeterSamples)
        XCTAssertEqual(try XCTUnwrap(day(matched: 76).selfSufficiency), 0.75, accuracy: 0.001)
    }

    // MARK: - Calendrier

    func testWeekStartsOnMondayWhateverTheLocale() {
        // 2026-12-01 est un mardi.
        let keys = PeriodCalendar.dayKeys(.week, containing: date("2026-12-01"))
        XCTAssertEqual(keys.first, "2026-11-30")
        XCTAssertEqual(keys.last, "2026-12-06")
        XCTAssertEqual(keys.count, 7)
    }

    func testMonthTicksSitInTheMiddleOfTheirBar() {
        // Octobre 2026 contient le passage à l'heure d'hiver.
        let bars = PeriodCalendar.bars(.month, containing: date("2026-10-15"), totals: [:])
        let ticks = PeriodCalendar.dayTicks(bars, every: 5)
        XCTAssertEqual(ticks.map(PeriodCalendar.dayKey),
                       ["2026-10-01", "2026-10-06", "2026-10-11", "2026-10-16",
                        "2026-10-21", "2026-10-26", "2026-10-31"])
        XCTAssertEqual(Set(ticks.map { PeriodCalendar.calendar.component(.hour, from: $0) }), [12])
        XCTAssertEqual(PeriodCalendar.dayTicks([], every: 5), [])
    }

    func testDaysAcrossDaylightSavingChangesAreDistinct() {
        // Passage à l'heure d'été le dimanche 29 mars, à l'heure d'hiver le 25 octobre.
        let spring = PeriodCalendar.dayKeys(.week, containing: date("2026-03-29"))
        XCTAssertEqual(spring, ["2026-03-23", "2026-03-24", "2026-03-25", "2026-03-26",
                                "2026-03-27", "2026-03-28", "2026-03-29"])
        let march = PeriodCalendar.dayKeys(.month, containing: date("2026-03-15"))
        XCTAssertEqual(march.count, 31)
        XCTAssertEqual(Set(march).count, 31)
        let october = PeriodCalendar.dayKeys(.month, containing: date("2026-10-25"))
        XCTAssertEqual(october.first, "2026-10-01")
        XCTAssertEqual(october.last, "2026-10-31")
        XCTAssertEqual(Set(october).count, 31)
    }

    func testShiftMovesByWholePeriods() {
        let previous = PeriodCalendar.shift(.month, date("2026-03-31"), by: -1)
        XCTAssertEqual(PeriodCalendar.dayKeys(.month, containing: previous).first, "2026-02-01")
        let nextYear = PeriodCalendar.shift(.year, date("2026-12-01"), by: 1)
        XCTAssertEqual(PeriodCalendar.dayKey(nextYear).prefix(4), "2027")
    }

    // MARK: - DayTotals

    func testGridIsUnknownWithoutSmartCTSamples() {
        XCTAssertNil(totals("2026-11-30", grid: 0, gridSamples: 0).gridWh)
        XCTAssertEqual(totals("2026-11-30", grid: 0, gridSamples: 5).gridWh, 0)
    }

    func testPartialDayIsFlagged() {
        XCTAssertFalse(totals("2026-11-30", homeSlots: 288).measured().isPartial)
        XCTAssertTrue(totals("2026-11-30", homeSlots: 48).measured().isPartial)
        XCTAssertTrue(totals("2026-11-30", homeSlots: 48).isMeasured)
        XCTAssertFalse(totals("2026-11-30", homeSlots: 0).isMeasured)
    }

    func testTotalsFromDayCurvesCountCoverage() {
        var curves = DayCurves(day: "2026-11-30")
        let t0 = date("2026-11-30").addingTimeInterval(10 * 3600)
        curves.ingest(.init(solar: 100, home: 300, battery: 200, soc: 50, gridToHome: nil),
                      at: t0, minuteOfDay: 600, maxDt: 60)
        curves.ingest(.init(solar: 100, home: 300, battery: -100, soc: 50, gridToHome: nil),
                      at: t0.addingTimeInterval(30), minuteOfDay: 600, maxDt: 60)
        curves.ingest(.init(solar: 100, home: 300, battery: 0, soc: 50, gridToHome: 40),
                      at: t0.addingTimeInterval(330), minuteOfDay: 605, maxDt: 60)
        let result = DayTotals(curves: curves)
        XCTAssertEqual(result.day, "2026-11-30")
        XCTAssertEqual(result.homeSlots, 2)
        XCTAssertEqual(result.gridSamples, 1)
        XCTAssertEqual(result.homeWh, curves.homeWh)
        XCTAssertEqual(result.chargedWh, curves.chargedWh)
    }

    func testMergingKeepsTheBestCoveredValues() {
        let mac = totals("2026-11-30", home: 800, grid: 0, gridSamples: 0, homeSlots: 100)
        let pi = totals("2026-11-30", home: 2000, grid: 120, gridSamples: 900, homeSlots: 288)
        let merged = mac.merging(pi)
        XCTAssertEqual(merged.homeWh, 2000)
        XCTAssertEqual(merged.gridWh, 120)
        XCTAssertEqual(merged.homeSlots, 288)
        XCTAssertEqual(mac.merging(totals("2026-11-29")), mac)   // autre jour : ignoré
    }

    // MARK: - Autosuffisance

    /// Une journée : `ct` dit si le Smart CT répond dans la tranche.
    private func curves(_ day: String, slots: Range<Int>, home: Double = 400, grid: Double = 100,
                        ct: (Int) -> Bool) -> DayCurves {
        var curves = DayCurves(day: day)
        for slot in slots {
            curves.ingest(.init(solar: 0, home: home, battery: 0, gridToHome: ct(slot) ? grid : nil),
                          at: date(day).addingTimeInterval(Double(slot) * 300), minuteOfDay: slot * 5, maxDt: 300)
        }
        return curves
    }

    func testSelfSufficiencyUsesOnlySlotsWithBothMeasures() throws {
        // CT présent 60 % du temps : un ratio sur les totaux donnerait 85 %.
        let totals = DayTotals(curves: curves("2026-12-14", slots: 0..<100) { $0 < 60 })
        XCTAssertEqual(try XCTUnwrap(totals.selfSufficiency), 0.75, accuracy: 0.001)
        XCTAssertEqual(totals.matchedSlots, 60)
    }

    func testSelfSufficiencyIsUnknownWithoutEnoughSmartCT() {
        XCTAssertNil(DayTotals(curves: curves("2026-12-16", slots: 0..<288) { _ in false }).selfSufficiency)
        XCTAssertNil(DayTotals(curves: curves("2026-12-16", slots: 0..<288) { $0 < 10 }).selfSufficiency)
        XCTAssertNil(totals("2026-12-16").selfSufficiency, "collecteur antérieur : inconnu, pas 100 %")
    }

    func testMergingTakesSelfSufficiencyFromOneSource() throws {
        let mac = DayTotals(curves: curves("2026-12-14", slots: 0..<50, home: 900, grid: 0) { _ in true })
        let pi = DayTotals(curves: curves("2026-12-14", slots: 0..<288) { _ in true })
        XCTAssertEqual(try XCTUnwrap(mac.merging(pi).selfSufficiency), 0.75, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(pi.merging(mac).selfSufficiency), 0.75, accuracy: 0.001)
        // Mac couvert 50 tranches sur les 288 du collecteur ancien : insuffisant.
        XCTAssertNil(mac.merging(totals("2026-12-14")).selfSufficiency)
    }

    /// Maison réelle 400 W : 100 W du SolarFlow, 300 W du réseau. `ct` dit, par
    /// échantillon, si le Smart CT a répondu.
    private func house(samplesPerSlot: Int, ct: (Int) -> Bool) -> DayCurves {
        var result = DayCurves(day: "2026-12-14")
        for slot in 0..<DayCurves.bucketCount {
            for sample in 0..<samplesPerSlot {
                let hasCT = ct(sample)
                result.ingest(.init(solar: 0, home: hasCT ? 400 : 100, battery: 0, gridToHome: hasCT ? 300 : nil),
                              at: Date(timeIntervalSince1970: Double(slot * 300 + sample)),
                              minuteOfDay: slot * 5, maxDt: 60)
            }
        }
        return result
    }

    func testMergedCurvesKeepHomeAndGridFromTheSameSource() throws {
        let mac = house(samplesPerSlot: 60) { _ in false }
        let pi = house(samplesPerSlot: 20) { _ in true }
        for merged in [mac.merging(pi), pi.merging(mac)] {
            XCTAssertEqual(try XCTUnwrap(DayTotals(curves: merged).selfSufficiency), 0.25, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(merged.selfSufficiencyMeans[0]), 0.25, accuracy: 0.001)
            XCTAssertEqual(merged.home.means[0], 400)
        }
    }

    func testSlotsWithUnstableMeterHaveNoSelfSufficiency() throws {
        let unstable = house(samplesPerSlot: 20) { $0 % 2 == 0 }
        XCTAssertNil(DayTotals(curves: unstable).selfSufficiency)
        XCTAssertNil(unstable.selfSufficiencyMeans[0])
        // Un raté isolé sur vingt ne retire pas la tranche.
        let oneMiss = house(samplesPerSlot: 20) { $0 != 0 }
        XCTAssertEqual(try XCTUnwrap(DayTotals(curves: oneMiss).selfSufficiency), 0.25, accuracy: 0.05)
    }

    /// Limite de couverture d'une tranche, identique dans le collecteur.
    func testSlotCoverageLimitIsNinetyPercent() {
        XCTAssertNotNil(house(samplesPerSlot: 20) { $0 >= 2 }.selfSufficiencyMeans[0])
        XCTAssertNil(house(samplesPerSlot: 20) { $0 >= 3 }.selfSufficiencyMeans[0])
    }

    /// Sauvegardes successives du Mac : le Smart CT décroche en cours de
    /// tranche, l'état le plus récent remplace quand même l'ancien.
    func testLaterSnapshotOfTheSameSourceWins() {
        let early = house(samplesPerSlot: 12) { _ in true }
        let late = house(samplesPerSlot: 60) { $0 < 12 }
        XCTAssertEqual(late.merging(early, sameSource: true).home, late.home)
        XCTAssertEqual(early.merging(late, sameSource: true).home, late.home)
        XCTAssertEqual(early.merging(late, sameSource: true).grid, late.grid)
    }

    func testPeriodSelfSufficiencyIsWeightedByEnergyAndSkipsUnknownDays() throws {
        let data = [
            "2026-11-30": DayTotals(curves: curves("2026-11-30", slots: 0..<288, home: 100, grid: 0) { _ in true }),
            "2026-12-01": DayTotals(curves: curves("2026-12-01", slots: 0..<288, home: 300, grid: 300) { _ in true }),
            "2026-12-02": DayTotals(curves: curves("2026-12-02", slots: 0..<288) { _ in false }),
        ]
        let summary = PeriodCalendar.summary(.week, containing: date("2026-12-01"), totals: data, now: at("2026-12-02", 23))
        XCTAssertEqual(try XCTUnwrap(summary.selfSufficiency), 0.25, accuracy: 0.001)
        XCTAssertEqual(summary.selfSufficiencyDays, 2)
        let bars = PeriodCalendar.bars(.week, containing: date("2026-12-01"), totals: data)
        XCTAssertEqual(try XCTUnwrap(bars[0].selfSufficiency), 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(bars[1].selfSufficiency), 0, accuracy: 0.001)
        XCTAssertNil(bars[2].selfSufficiency)
        XCTAssertNil(bars[3].selfSufficiency)
    }

    /// JSON au format exact de `period_totals()` du collecteur Python.
    func testDecodesCollectorJSON() throws {
        let json = """
        [{"day": "2026-11-29", "solarWh": 20.0, "homeWh": 10.0, "chargedWh": 3.3,
          "dischargedWh": 0.0, "gridToHomeWh": 1.6, "homeSlots": 2, "gridSamples": 3}]
        """.data(using: .utf8)!
        let rows = try JSONDecoder().decode([DayTotals].self, from: json)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].day, "2026-11-29")
        XCTAssertEqual(rows[0].gridWh, 1.6)
        XCTAssertEqual(rows[0].homeSlots, 2)
    }

    // MARK: - Jours incomplets

    private func at(_ day: String, _ hour: Double) -> Date { date(day).addingTimeInterval(hour * 3600) }

    /// Aujourd'hui se juge sur le temps écoulé : à 8 h, 8 h de mesures suffisent.
    func testTodayIsJudgedOnElapsedTime() {
        let today = totals("2026-12-01", homeSlots: 96)
        XCTAssertFalse(today.measured(now: at("2026-12-01", 8)).isPartial)
        XCTAssertTrue(today.measured(now: at("2026-12-01", 16)).isPartial)
        XCTAssertTrue(today.measured(now: at("2026-12-02", 1)).isPartial)
        // Juste après minuit, quelques minutes de manque ne disent rien.
        XCTAssertFalse(totals("2026-12-01", homeSlots: 2).measured(now: at("2026-12-01", 0.5)).isPartial)
        XCTAssertEqual(PeriodCalendar.expectedSlots("2026-12-02", now: at("2026-12-01", 8)), 0)
    }

    /// Les 23 heures du passage à l'heure d'été ne rendent pas le jour partiel.
    func testSpringDayIsComplete() {
        XCTAssertFalse(totals("2026-03-29", homeSlots: 276).measured().isPartial)
    }

    func testBarsMarkPartialDaysAndMonths() {
        let now = at("2026-12-04", 12)
        let data = ["2026-11-30": totals("2026-11-30"), "2026-12-01": totals("2026-12-01", homeSlots: 144),
                    "2026-12-04": totals("2026-12-04", homeSlots: 143)]
        let week = PeriodCalendar.bars(.week, containing: date("2026-12-01"), totals: data, now: now)
        XCTAssertEqual(week.map(\.measured.isPartial), [false, true, false, false, false, false, false])
        // Un mois compte aussi ses jours sans aucune mesure, mais pas les jours à venir.
        let year = PeriodCalendar.bars(.year, containing: date("2026-12-01"), totals: data, now: now)
        XCTAssertTrue(year[10].measured.isPartial)
        XCTAssertTrue(year[11].measured.isPartial)
        var december: [String: DayTotals] = [:]
        for day in 1...3 { december["2026-12-0\(day)"] = totals("2026-12-0\(day)") }
        december["2026-12-04"] = totals("2026-12-04", homeSlots: 144)
        XCTAssertFalse(PeriodCalendar.bars(.year, containing: now, totals: december, now: now)[11].measured.isPartial)
    }

    /// Le Smart CT décroche : le réseau est incomplet, la consommation non.
    func testMeterGapMarksOnlyTheGrid() throws {
        let day = DayTotals(curves: curves("2026-12-01", slots: 0..<288) { $0 < 100 })
        XCTAssertFalse(day.measured().isPartial)
        XCTAssertTrue(day.gridMeasured().isPartial)
        XCTAssertEqual(try XCTUnwrap(day.meterGap()).measuredSlots, 100)
        let bar = PeriodCalendar.bars(.week, containing: date("2026-12-01"), totals: [day.day: day])[1]
        XCTAssertFalse(bar.measured.isPartial)
        XCTAssertTrue(bar.gridMeasured.isPartial)
        // Tout manque en même temps : l'avertissement du jour suffit.
        XCTAssertNil(DayTotals(curves: curves("2026-12-01", slots: 0..<100) { _ in true }).meterGap())
    }

    /// Un Smart CT qui rate une mesure sur cinq toute la journée ne couvre aucune
    /// tranche : c'est le pire cas, il doit être signalé.
    func testUnstableMeterAllDayIsFlagged() throws {
        let day = DayTotals(curves: house(samplesPerSlot: 20) { $0 % 5 != 0 })
        XCTAssertEqual(day.matchedSlots, 0)
        XCTAssertTrue(day.gridMeasured().isPartial)
        XCTAssertEqual(try XCTUnwrap(day.meterGap()).measuredSlots, 0)
        XCTAssertFalse(totals("2026-12-14", grid: 0, gridSamples: 0).gridMeasured().isPartial, "sans Smart CT, pas de barre")
    }

    /// Le soutirage retenu vient du collecteur : sa couverture aussi.
    func testMergedGridCoverageFollowsTheBestSource() {
        let old = totals("2026-12-14")
        let mac = DayTotals(curves: curves("2026-12-14", slots: 0..<24) { _ in true })
        XCTAssertFalse(old.gridMeasured().isPartial, "collecteur antérieur, sans matchedSlots")
        XCTAssertTrue(mac.gridMeasured().isPartial)
        XCTAssertFalse(mac.merging(old).gridMeasured().isPartial)
        XCTAssertFalse(old.merging(mac).merging(mac).gridMeasured().isPartial)
    }

    /// 25 octobre 2026, 4 h à Paris : 5 heures réelles, 4 heures de tranches.
    func testRepeatedHourIsExpectedOnce() throws {
        try XCTSkipUnless(TimeZone.current.identifier == "Europe/Paris", "heure de Paris")
        let now = at("2026-10-25", 5)
        XCTAssertEqual(PeriodCalendar.expectedSlots("2026-10-25", now: now), 48)
        XCTAssertFalse(totals("2026-10-25", homeSlots: 48).measured(now: now).isPartial)
    }

    // MARK: - Barres

    func testWeekHasOneBarPerDayWithGapsForMissingDays() {
        let data = ["2026-11-30": totals("2026-11-30", home: 1000),
                    "2026-12-02": totals("2026-12-02", home: 3000)]
        let bars = PeriodCalendar.bars(.week, containing: date("2026-12-01"), totals: data)
        XCTAssertEqual(bars.count, 7)
        XCTAssertEqual(bars[0].homeWh, 1000)
        XCTAssertNil(bars[1].homeWh)                       // jour sans mesure : trou, pas zéro
        XCTAssertEqual(bars[2].homeWh, 3000)
        XCTAssertEqual(bars[0].measuredDays, 1)
        XCTAssertEqual(bars[1].measuredDays, 0)
    }

    func testYearHasOneBarPerMonthSummingMeasuredDays() {
        let data = ["2026-11-29": totals("2026-11-29", home: 1000, grid: 0, gridSamples: 0),
                    "2026-11-30": totals("2026-11-30", home: 2000, grid: 40),
                    "2026-12-01": totals("2026-12-01", home: 500, grid: 0, gridSamples: 0)]
        let bars = PeriodCalendar.bars(.year, containing: date("2026-06-15"), totals: data)
        XCTAssertEqual(bars.count, 12)
        XCTAssertEqual(bars[10].homeWh, 3000)              // novembre
        XCTAssertEqual(bars[10].measuredDays, 2)
        XCTAssertEqual(bars[10].gridWh, 40)                // un seul jour mesuré au CT
        XCTAssertEqual(bars[11].homeWh, 500)
        XCTAssertNil(bars[11].gridWh)                      // aucun jour mesuré au CT
        XCTAssertNil(bars[0].homeWh)
    }

    func testSummaryCountsOnlyElapsedDays() {
        let data = ["2026-11-30": totals("2026-11-30"),
                    "2026-12-01": totals("2026-12-01", homeSlots: 60)]
        let summary = PeriodCalendar.summary(.week, containing: date("2026-12-01"),
                                             totals: data, now: at("2026-12-01", 20))
        XCTAssertEqual(summary.elapsedDays, 2)             // lundi et mardi
        XCTAssertEqual(summary.measuredDays, 2)
        XCTAssertEqual(summary.partialDays, 1)
        XCTAssertEqual(summary.homeWh, 2000)
        XCTAssertEqual(summary.gridWh, 100)
    }
}
