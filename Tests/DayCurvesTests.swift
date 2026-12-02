import XCTest
import ZendureCore

final class DayCurvesTests: XCTestCase {

    private let day = "2026-11-30"
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func sample(solar: Double = 0, home: Double = 0, battery: Double = 0,
                        soc: Double? = nil, grid: Double? = nil) -> DayCurves.Sample {
        DayCurves.Sample(solar: solar, home: home, battery: battery,
                         soc: soc, gridToHome: grid)
    }

    func testBucketsWithoutSamplesAreGaps() {
        var curves = DayCurves(day: day)
        curves.ingest(sample(solar: 400), at: t0, minuteOfDay: 600, maxDt: 15)
        let means = curves.solar.means
        XCTAssertEqual(means.count, DayCurves.bucketCount)
        XCTAssertEqual(means[120], 400)          // 600 min / 5
        XCTAssertNil(means[119])                 // pas d'échantillon : trou, pas zéro
        XCTAssertNil(means[121])
    }

    func testBucketValueIsTheMeanNotThePeak() {
        var curves = DayCurves(day: day)
        // Batterie qui alterne décharge 600 W et charge 200 W dans la même tranche.
        curves.ingest(sample(battery: 600), at: t0, minuteOfDay: 600, maxDt: 15)
        curves.ingest(sample(battery: -200), at: t0.addingTimeInterval(5), minuteOfDay: 600, maxDt: 15)
        XCTAssertEqual(curves.battery.means[120]!, 200, accuracy: 0.001)
    }

    func testChargeAndDischargeIntegrateSeparately() {
        var curves = DayCurves(day: day)
        // 1 h de décharge à 360 W puis 1 h de charge à 720 W, pas de 10 s.
        var t = t0
        curves.ingest(sample(battery: 360), at: t, minuteOfDay: 0, maxDt: 15)
        for _ in 0..<360 { t += 10; curves.ingest(sample(battery: 360), at: t, minuteOfDay: 0, maxDt: 15) }
        for _ in 0..<360 { t += 10; curves.ingest(sample(battery: -720), at: t, minuteOfDay: 60, maxDt: 15) }
        XCTAssertEqual(curves.dischargedWh, 360, accuracy: 0.5)
        XCTAssertEqual(curves.chargedWh, 720, accuracy: 0.5)
    }

    func testSleepGapIsCappedAndLeavesHoles() {
        var curves = DayCurves(day: day)
        curves.ingest(sample(home: 500), at: t0, minuteOfDay: 600, maxDt: 15)
        // Le Mac dort 2 h : le pas est borné et les tranches intermédiaires restent vides.
        curves.ingest(sample(home: 500), at: t0.addingTimeInterval(7200), minuteOfDay: 720, maxDt: 15)
        XCTAssertEqual(curves.homeWh, 500 * 15 / 3600, accuracy: 0.001)
        XCTAssertNil(curves.home.means[130])
    }

    func testGridIsRecordedOnlyWhenMeasured() {
        var curves = DayCurves(day: day)
        curves.ingest(sample(grid: nil), at: t0, minuteOfDay: 600, maxDt: 15)
        XCTAssertTrue(curves.grid.isEmpty)
        curves.ingest(sample(grid: 120), at: t0.addingTimeInterval(10), minuteOfDay: 600, maxDt: 15)
        XCTAssertEqual(curves.grid.means[120], 120)
        XCTAssertEqual(curves.gridToHomeWh, 120 * 10 / 3600, accuracy: 0.001)
    }

    func testSocIsAveragedPerBucket() {
        var curves = DayCurves(day: day)
        curves.ingest(sample(soc: 40), at: t0, minuteOfDay: 600, maxDt: 15)
        curves.ingest(sample(soc: 42), at: t0.addingTimeInterval(5), minuteOfDay: 601, maxDt: 15)
        XCTAssertEqual(curves.soc.means[120]!, 41, accuracy: 0.001)
        XCTAssertNil(curves.soc.means[0])
    }

    func testResetSampleClockCreditsNothingAcrossOutage() {
        var curves = DayCurves(day: day)
        curves.ingest(sample(solar: 600), at: t0, minuteOfDay: 600, maxDt: 15)
        curves.resetSampleClock()
        curves.ingest(sample(solar: 600), at: t0.addingTimeInterval(10), minuteOfDay: 600, maxDt: 15)
        XCTAssertEqual(curves.solarWh, 0)
    }

    func testCodableRoundTrip() throws {
        var curves = DayCurves(day: day)
        curves.ingest(sample(solar: 300, home: 200, battery: -100, soc: 55, grid: 20),
                      at: t0, minuteOfDay: 700, maxDt: 15)
        let data = try JSONEncoder().encode(curves)
        let decoded = try JSONDecoder().decode(DayCurves.self, from: data)
        XCTAssertEqual(decoded, curves)
    }

    func testOutOfRangeMinuteIsClamped() {
        var curves = DayCurves(day: day)
        curves.ingest(sample(solar: 10), at: t0, minuteOfDay: 1500, maxDt: 15)
        XCTAssertEqual(curves.solar.means.last!, 10)
    }

    // MARK: - Fusion avec le collecteur

    /// JSON au format exact du collecteur Python (`curves()`), sans `lastSampleAt`.
    private func collectorJSON(day: String, solarBucket: Int, value: Double, count: Int,
                               solarWh: Double) -> Data {
        func series(_ bucket: Int?, _ v: Double, _ n: Int) -> [String: Any] {
            var sums = [Double](repeating: 0, count: 288), counts = [Int](repeating: 0, count: 288)
            if let bucket { sums[bucket] = v * Double(n); counts[bucket] = n }
            return ["sum": sums, "count": counts]
        }
        let object: [String: Any] = [
            "day": day,
            "solar": series(solarBucket, value, count), "home": series(nil, 0, 0),
            "battery": series(nil, 0, 0), "soc": series(nil, 0, 0), "grid": series(nil, 0, 0),
            "solarWh": solarWh, "homeWh": 0, "chargedWh": 0, "dischargedWh": 0, "gridToHomeWh": 0,
        ]
        return try! JSONSerialization.data(withJSONObject: object)
    }

    func testDecodesCollectorJSON() throws {
        let curves = try JSONDecoder().decode(
            DayCurves.self, from: collectorJSON(day: day, solarBucket: 100, value: 500, count: 4, solarWh: 1234))
        XCTAssertTrue(curves.isValid)
        XCTAssertEqual(curves.solar.means[100], 500)
        XCTAssertEqual(curves.solarWh, 1234)
        XCTAssertNil(curves.lastSampleAt)
    }

    func testMergeFillsGapsFromCollectorAndKeepsBestTotals() throws {
        var local = DayCurves(day: day)
        local.ingest(sample(solar: 300), at: t0, minuteOfDay: 600, maxDt: 15)   // tranche 120
        let remote = try JSONDecoder().decode(
            DayCurves.self, from: collectorJSON(day: day, solarBucket: 100, value: 500, count: 4, solarWh: 1234))
        let merged = local.merging(remote)
        XCTAssertEqual(merged.solar.means[100], 500)   // trou local comblé par le collecteur
        XCTAssertEqual(merged.solar.means[120], 300)   // tranche locale conservée
        XCTAssertEqual(merged.solarWh, 1234)
    }

    func testMergePrefersBetterFilledBucket() throws {
        var local = DayCurves(day: day)
        local.ingest(sample(solar: 300), at: t0, minuteOfDay: 500, maxDt: 15)   // 1 échantillon, tranche 100
        let remote = try JSONDecoder().decode(
            DayCurves.self, from: collectorJSON(day: day, solarBucket: 100, value: 500, count: 4, solarWh: 0))
        XCTAssertEqual(local.merging(remote).solar.means[100], 500)
    }

    func testMergeIgnoresOtherDayOrMalformedData() throws {
        let local = DayCurves(day: day)
        let otherDay = try JSONDecoder().decode(
            DayCurves.self, from: collectorJSON(day: "2026-11-29", solarBucket: 1, value: 9, count: 1, solarWh: 9))
        XCTAssertEqual(local.merging(otherDay), local)
        var object = try JSONSerialization.jsonObject(
            with: collectorJSON(day: day, solarBucket: 1, value: 9, count: 1, solarWh: 9)) as! [String: Any]
        object["solar"] = ["sum": [1.0], "count": [1]]
        let short = try JSONDecoder().decode(DayCurves.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(short.isValid)
        XCTAssertEqual(local.merging(short), local)
    }
}
