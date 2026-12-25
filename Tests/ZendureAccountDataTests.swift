import XCTest
import ZendureCore

/// Conversion des données du compte Zendure, sur des réponses fabriquées de même
/// forme que les vraies (qui révèlent les habitudes d'un foyer).
final class ZendureAccountDataTests: XCTestCase {
    private let session = ZendureAppAPI.Session(accessToken: "tok", serverNodeUrl: URL(string: "https://node.zendure.tech/eu")!)
    private let device = ZendureAppAPI.AppDevice(id: "42", idIsNumeric: true, snNumber: nil, name: "Hub")
    private let day = "2026-06-15"

    private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: ["code": 200, "success": true, "data": object]) }

    private func entries(_ minutes: Range<Int> = 0..<1440, value: (Int) -> Double) -> [[String: Any]] {
        minutes.map { ["dateTime": String(format: "%@ %02d:%02d", day, $0 / 60, $0 % 60), "data": value($0), "source": 1, "sortNo": $0, "reason": 0] }
    }

    private let unused: [[String: Any]] = [["dateTime": "", "data": 0, "source": 6, "sortNo": -1, "reason": 0]]

    /// Solaire 50 + 100 + 150 W de 10 h à 14 h, charge 200 W au même moment, décharge
    /// 120 W et fourniture 120 W le soir ; la maison reçoit 100 W à midi.
    private func energy(solarWh: Double = 1200, homeWh: Double = 880) -> Data {
        func noon(_ watts: Double) -> (Int) -> Double { { (600..<840).contains($0) ? watts : 0 } }
        func evening(_ minute: Int) -> Double { (1200..<1440).contains(minute) ? 120 : 0 }
        return json(["solar": solarWh, "home": homeWh, "batteryOutput": 800, "batteryInput": 480, "type": 0,
                     "data": ["1": entries(value: noon(50)), "5": entries(value: noon(100)), "14": entries(value: noon(150)),
                              "2": entries(value: evening), "3": entries { evening($0) + noon(100)($0) },
                              "4": entries(value: noon(200)), "6": unused]])
    }

    private func level(_ start: Int = 0, _ percent: Double = 50) -> Data {
        json(["energyVos": entries { $0 >= start ? percent : 0 }])
    }

    func testRequests() throws {
        func body(_ request: URLRequest) throws -> [String: Any] {
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Blade-Auth"), "bearer tok")
            return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        }
        let detail = ZendureAppAPI.detailRequest(session: session, device: device)
        XCTAssertEqual(detail.url?.absoluteString, "https://node.zendure.tech/eu/device/solarFlow/detail")
        XCTAssertEqual(try body(detail)["deviceId"] as? Int, 42)
        let totals = ZendureAppAPI.dailyTotalsRequest(session: session, device: device, from: "2026-06-01", to: "2026-06-30")
        XCTAssertEqual(totals.url?.path, "/eu/tdengine/device/solarFlow/energy")
        XCTAssertEqual(try body(totals)["type"] as? Int, 1)
        XCTAssertEqual(try body(totals)["endDate"] as? String, "2026-06-30")
        let level = ZendureAppAPI.levelRequest(session: session, device: device, date: day)
        XCTAssertEqual(level.url?.path, "/eu/tdengine/device/solarFlow/electric")
        XCTAssertEqual(try body(level)["type"] as? Int, 0)
    }

    // MARK: - En direct

    private func detail(_ changes: [String: Any] = [:]) -> Data {
        json(["solarInputPower": 500, "outputHomePower": 150, "packInputPower": 0, "outputPackPower": 350, "gridInputPower": 0,
              "electricLevel": 80, "minSoc": 200, "socSet": 1000, "outputLimit": 133, "packNum": 1,
              "packDataList": [["packType": 1]], "updateTime": "2026-06-15T10:00:00Z"].merging(changes) { $1 })
    }

    func testDetail() throws {
        let state = try XCTUnwrap(ZendureAppAPI.parseDetail(detail()))
        XCTAssertEqual(state.device.solar, 500)
        XCTAssertEqual(state.device.packOut, 350)
        XCTAssertEqual(state.device.soc, 80)
        XCTAssertEqual(state.device.socMin, 20)
        XCTAssertEqual(state.device.socMax, 100)
        XCTAssertNil(state.device.outputLimit, "consigne du moment, pas un réglage")
        XCTAssertNil(BatteryPack.totalCapacityWh(packTypes: state.device.packTypes))
        XCTAssertEqual(state.updatedAt, ISO8601DateFormatter().date(from: "2026-06-15T10:00:00Z"))
        XCTAssertNotNil(try ZendureAppAPI.parseDetail(detail(["updateTime": "2026-06-15T10:00:00.241Z"])))
    }

    func testDetailWithoutBatteryOrTimestamp() throws {
        XCTAssertNil(try ZendureAppAPI.parseDetail(detail(["packNum": 0, "packDataList": [Any](), "electricLevel": 0])), "Smart CT")
        for key in ["electricLevel", "solarInputPower", "outputHomePower", "packInputPower", "outputPackPower"] {
            XCTAssertThrowsError(try ZendureAppAPI.parseDetail(detail([key: NSNull()])), "\(key) absent n'est pas 0") {
                XCTAssertEqual($0 as? ZendureAppAPI.APIError, .missingDetail)
            }
        }
        XCTAssertEqual(try ZendureAppAPI.parseDetail(detail(["gridInputPower": NSNull()]))?.device.gridIn, 0)
        XCTAssertThrowsError(try ZendureAppAPI.parseDetail(detail(["updateTime": NSNull()])), "une mesure sans heure n'est pas « en direct »")
    }

    /// Un nombre aberrant ne fait ni planter ni afficher n'importe quoi.
    func testAbsurdNumbersAreRejected() throws {
        for value in ["nan", "inf", "-inf", "1e300"] as [Any] + [1e300] {
            XCTAssertNil(ZendureAppAPI.number(value))
            XCTAssertThrowsError(try ZendureAppAPI.parseDetail(detail(["solarInputPower": value])))
            XCTAssertEqual(try ZendureAppAPI.parseDetail(detail(["packNum": value]))?.device.packs, 1)
        }
        XCTAssertEqual(try ZendureAppAPI.parseDetail(detail(["packNum": 1_000_000_000]))?.device.packs, 64)
        XCTAssertEqual(ZendureAppAPI.number("12.5"), 12.5)
    }

    func testSilentBatteryIsLeftOut() throws {
        let fresh = try XCTUnwrap(ZendureAppAPI.parseDetail(detail()))
        let silent = try XCTUnwrap(ZendureAppAPI.parseDetail(detail(["updateTime": "2026-06-14T10:00:00Z", "gridInputPower": 40])))
        let result = try XCTUnwrap(ZendureAppAPI.combinedNow([fresh, silent], now: fresh.updatedAt))
        XCTAssertEqual(result.silentDevices, 1)
        XCTAssertEqual(result.now.age, 0)
        XCTAssertEqual(result.now.solar, 500)
        XCTAssertEqual(ZendureAppAPI.combinedNow([silent], now: fresh.updatedAt)?.now.age, 86_400, "seule, elle est montrée ancienne")
        XCTAssertEqual(ZendureAppAPI.combinedNow([fresh], now: fresh.updatedAt.addingTimeInterval(-3600))?.now.age, 3600, "datée du futur")
        let ahead = try XCTUnwrap(ZendureAppAPI.parseDetail(detail(["updateTime": "2026-06-15T11:00:00Z"])))
        let kept = ZendureAppAPI.combinedNow([fresh, ahead], now: fresh.updatedAt)
        XCTAssertEqual(kept?.silentDevices, 1, "celle dont l'horloge avance, pas l'autre")
        XCTAssertEqual(kept?.now.age, 0)
    }

    func testCombinedNow() throws {
        let a = try XCTUnwrap(ZendureAppAPI.parseDetail(detail()))
        let b = try XCTUnwrap(ZendureAppAPI.parseDetail(detail(["packInputPower": 100, "outputPackPower": 0, "electricLevel": 40, "packNum": 3,
                                                                "packDataList": [1, 2, 3], "updateTime": "2026-06-15T09:59:30Z"])))
        let now = try XCTUnwrap(ZendureAppAPI.combinedNow([a, b], now: a.updatedAt.addingTimeInterval(5))).now
        XCTAssertEqual(now.age, 35, "la mesure la plus ancienne")
        XCTAssertEqual(now.solar, 1000)
        XCTAssertEqual(now.battery, -250)
        XCTAssertEqual(now.soc, 50)
        XCTAssertEqual(now.home, 300)
        XCTAssertNil(now.gridToHome)
        XCTAssertNil(ZendureAppAPI.combinedNow([], now: .now))
    }

    // MARK: - Un jour

    private func combine(_ batteries: [(ZendureAppAPI.DeviceDay, Int)]) -> ZendureAppAPI.InstallationDay? {
        ZendureAppAPI.combinedDay(day, batteries: batteries)
    }

    func testDayCurves() throws {
        let one = try ZendureAppAPI.parseDay(day, energy: energy(), level: level(0, 80))
        let three = try ZendureAppAPI.parseDay(day, energy: energy(), level: level(0, 40))
        XCTAssertEqual(one.mismatched, [])
        let result = try XCTUnwrap(combine([(one, 1), (three, 3)]))
        let curves = result.curves
        XCTAssertEqual(result.hidden, [])
        XCTAssertEqual(result.silentDevices, 0)
        XCTAssertEqual(curves.solar.means[12 * 12], 600)
        XCTAssertEqual(curves.battery.means[12 * 12], -400)
        XCTAssertEqual(curves.battery.means[21 * 12], 240)
        XCTAssertEqual(curves.home.means[21 * 12], 240)
        XCTAssertEqual(curves.soc.means[0], 50, "pondéré par les packs")
        XCTAssertEqual(curves.solarWh, 2400)
        XCTAssertEqual(curves.chargedWh, 1600)
        XCTAssertEqual(curves.dischargedWh, 960)
        XCTAssertTrue(curves.grid.isEmpty)
        XCTAssertNil(result.totals.gridWh)
        XCTAssertNil(result.totals.selfSufficiency, "jamais 100 % faute de compteur")
        XCTAssertFalse(result.totals.measured(now: .now).isPartial)
    }

    /// Avant la mise en service, ou plus tard dans la journée : 0 W et niveau 0.
    func testMinutesWithoutLevelAreHoles() throws {
        let parsed = try ZendureAppAPI.parseDay(day, energy: energy(), level: level(720))
        let result = try XCTUnwrap(combine([(parsed, 1)]))
        XCTAssertNil(result.curves.solar.means[11 * 12])
        XCTAssertNil(result.curves.home.means[0])
        XCTAssertEqual(result.curves.solar.means[12 * 12], 300)
        XCTAssertEqual(result.curves.solarWh, 1200, "le total de Zendure reste entier")
        XCTAssertTrue(result.totals.measured(now: .now).isPartial)
    }

    func testCombinedDayNeedsEveryMeasuredBattery() throws {
        let full = try ZendureAppAPI.parseDay(day, energy: energy(), level: level())
        let late = try ZendureAppAPI.parseDay(day, energy: energy(), level: level(720))
        let empty = json(["solar": 0, "home": 0, "batteryInput": 0, "batteryOutput": 0, "data": [String: Any](), "energyVos": [Any]()])
        let silent = try ZendureAppAPI.parseDay(day, energy: empty, level: empty)
        XCTAssertFalse(silent.isMeasured)
        let result = try XCTUnwrap(combine([(full, 1), (late, 1), (silent, 1)]))
        XCTAssertNil(result.curves.solar.means[11 * 12])
        XCTAssertEqual(result.curves.solar.means[12 * 12], 600)
        XCTAssertEqual(result.silentDevices, 1)
        XCTAssertNil(combine([(silent, 1)]))
    }

    /// Modèle dont les séries ont un autre sens : le total reste, la courbe non.
    func testCurveThatContradictsItsTotalIsHidden() throws {
        let parsed = try ZendureAppAPI.parseDay(day, energy: energy(solarWh: 1500, homeWh: 100), level: level())
        XCTAssertEqual(parsed.mismatched, [.solar, .supplied])
        let result = try XCTUnwrap(combine([(parsed, 1)]))
        XCTAssertEqual(result.hidden, [.solar, .supplied])
        XCTAssertTrue(result.curves.solar.isEmpty)
        XCTAssertTrue(result.curves.home.isEmpty)
        XCTAssertFalse(result.curves.battery.isEmpty)
        XCTAssertEqual(result.totals.solarWh, 1500)
        XCTAssertTrue(result.totals.isMeasured, "une courbe masquée ne retire pas le jour")
        XCTAssertEqual(try ZendureAppAPI.parseDay(day, energy: energy(solarWh: 1240), level: level()).mismatched, [], "3 % d'écart")
    }

    /// Absent n'est pas zéro ; abrégé par Zendure, si.
    func testAbsentAndUnusedSeries() throws {
        var fields: [String: Any] = ["solar": 0, "home": 0, "batteryOutput": 0, "batteryInput": 0]
        fields["data"] = ["1": unused, "5": unused, "14": unused, "2": unused, "3": unused, "4": unused]
        let still = try ZendureAppAPI.parseDay(day, energy: json(fields), level: level())
        XCTAssertEqual(still.mismatched, [])
        XCTAssertEqual(still.solar[0], 0)
        XCTAssertEqual(still.battery[0], 0)

        fields["data"] = [String: Any]()
        let unknown = try ZendureAppAPI.parseDay(day, energy: json(fields), level: level())
        XCTAssertEqual(unknown.mismatched, [.solar, .supplied, .battery])
        XCTAssertNil(unknown.solar[0])

        fields["home"] = nil
        XCTAssertThrowsError(try ZendureAppAPI.parseDay(day, energy: json(fields), level: level()))
    }

    /// Fin de l'heure d'été : l'heure répétée est moyennée sans fausser le total,
    /// et un niveau absent n'abaisse pas la moyenne.
    func testRepeatedHour() throws {
        let doubled = entries(value: { _ in 60 }) + entries(120..<180, value: { _ in 120 })
        let data = json(["solar": 0, "home": 1560, "batteryOutput": 0, "batteryInput": 0, "data": ["3": doubled]])
        let levels = json(["energyVos": entries(value: { _ in 50 }) + entries(120..<180, value: { _ in 0 })])
        let parsed = try ZendureAppAPI.parseDay(day, energy: data, level: levels)
        XCTAssertFalse(parsed.mismatched.contains(.supplied))
        XCTAssertEqual(parsed.supplied[150], 90)
        XCTAssertEqual(parsed.supplied[60], 60)
        XCTAssertEqual(parsed.level[150], 50)
    }

    func testOtherDaysAndFormatsAreIgnored() throws {
        let level = json(["energyVos": [["dateTime": "2026-06-14 07:12", "data": 50], ["dateTime": "2026-06-15 07:12:00", "data": 50],
                                        ["dateTime": "2026-06-15 25:00", "data": 50], ["dateTime": "2026-06-15 07:13", "data": 50]]])
        let parsed = try ZendureAppAPI.parseDay(day, energy: energy(), level: level)
        XCTAssertEqual(parsed.level.indices.filter { parsed.level[$0] != nil }, [433])
    }

    // MARK: - Totaux par jour

    private func days(_ values: [Double]) -> [[String: Any]] {
        values.enumerated().map { ["dateTime": String(format: "2026-06-%02d", $0.offset + 1), "data": $0.element] }
    }

    private func range(solar: Double = 100) -> Data {
        json(["type": 1, "solar": solar, "home": 60, "batteryInput": 11, "batteryOutput": 15,
              "data": ["1": days([5, 0, 15]), "5": days([10, 0, 20]), "14": days([20, 0, 30]),
                       "2": days([5, 0, 6]), "3": days([20, 0, 40]), "4": days([7, 0, 8]), "6": unused]])
    }

    func testDailyTotals() throws {
        let now = DayKey.date(from: "2026-06-03")!.addingTimeInterval(12 * 3600)
        let one = try ZendureAppAPI.parseDailyTotals(energy: range(), levels: json(["energyVos": days([60, 0, 55])]), now: now)
        XCTAssertEqual(one.days.map(\.day), ["2026-06-01", "2026-06-03"], "un jour sans niveau n'est pas un zéro mesuré")
        XCTAssertEqual(one.days.map(\.homeSlots), [288, 144], "aujourd'hui jusqu'à maintenant")
        XCTAssertEqual(one.hidden, [])
        let first = ZendureAppAPI.DailyTotals(days: [one.days[0]], hidden: [.solar])
        let both = ZendureAppAPI.combinedTotals([one, first])
        XCTAssertEqual(both.days.map(\.solarWh), [70, 65])
        XCTAssertEqual(both.days[0].chargedWh, 14)
        XCTAssertEqual(both.days[0].dischargedWh, 10)
        XCTAssertEqual(both.days[1].homeWh, 40)
        XCTAssertEqual(both.hidden, [.solar])
        XCTAssertEqual(both.incompleteDays, ["2026-06-03"])
        let later = ZendureAppAPI.DailyTotals(days: [one.days[1]], hidden: [])
        XCTAssertEqual(ZendureAppAPI.combinedTotals([one, later]).incompleteDays, [], "ajoutée le 3")
        XCTAssertNil(both.days[0].gridWh)
        XCTAssertNil(both.days[0].selfSufficiency)
    }

    func testDailyTotalsThatContradictTheRangeAreFlagged() throws {
        let totals = try ZendureAppAPI.parseDailyTotals(energy: range(solar: 900), levels: json(["energyVos": days([60, 0, 55])]), now: .now)
        XCTAssertEqual(totals.hidden, [.solar])
    }

    func testRefusedAndUnexpectedAnswers() {
        let refused = Data(#"{"code":401,"success":false,"data":null,"msg":"non"}"#.utf8)
        XCTAssertThrowsError(try ZendureAppAPI.parseDetail(refused)) { XCTAssertEqual(($0 as? ZendureAppAPI.APIError)?.isUnauthorized, true) }
        XCTAssertThrowsError(try ZendureAppAPI.parseDay(day, energy: energy(), level: refused))
        XCTAssertThrowsError(try ZendureAppAPI.parseDailyTotals(energy: Data("<html>".utf8), levels: refused, now: .now)) {
            XCTAssertEqual($0 as? ZendureAppAPI.APIError, .unreadable)
        }
    }
}
