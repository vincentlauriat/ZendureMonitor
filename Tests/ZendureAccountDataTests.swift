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

    /// Solaire 3 × 100 W de 10 h à 14 h, charge 200 W au même moment, décharge
    /// 120 W et fourniture 120 W le soir ; la maison reçoit 100 W à midi.
    private func energy(solarWh: Double = 1200, homeWh: Double = 880) -> Data {
        func noon(_ watts: Double) -> (Int) -> Double { { (600..<840).contains($0) ? watts : 0 } }
        func evening(_ minute: Int) -> Double { (1200..<1440).contains(minute) ? 120 : 0 }
        return json(["solar": solarWh, "home": homeWh, "batteryOutput": 800, "batteryInput": 480, "type": 0,
                     "data": ["1": entries(value: noon(100)), "5": entries(value: noon(100)), "14": entries(value: noon(100)),
                              "2": entries(value: evening), "3": entries { evening($0) + noon(100)($0) },
                              "4": entries(value: noon(200)), "6": unused]])
    }

    private func level(from start: Int = 0, _ percent: Double = 50) -> Data {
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
        XCTAssertThrowsError(try ZendureAppAPI.parseDetail(detail(["updateTime": NSNull()])), "une mesure sans heure n'est pas « en direct »")
    }

    func testCombinedNow() throws {
        let a = try XCTUnwrap(ZendureAppAPI.parseDetail(detail()))
        let b = try XCTUnwrap(ZendureAppAPI.parseDetail(detail(["packInputPower": 100, "outputPackPower": 0, "electricLevel": 40, "packNum": 3,
                                                                "packDataList": [1, 2, 3], "updateTime": "2026-06-15T09:59:30Z"])))
        let now = try XCTUnwrap(ZendureAppAPI.combinedNow([a, b], now: a.updatedAt.addingTimeInterval(5)))
        XCTAssertEqual(now.age, 35, "la mesure la plus ancienne")
        XCTAssertEqual(now.solar, 1000)
        XCTAssertEqual(now.battery, -250)
        XCTAssertEqual(now.soc, 50)
        XCTAssertEqual(now.home, 300)
        XCTAssertNil(now.gridToHome)
        XCTAssertNil(ZendureAppAPI.combinedNow([], now: .now))
    }

    // MARK: - Un jour

    func testDayCurves() throws {
        let parsed = try ZendureAppAPI.parseDay(energy: energy(), level: level())
        XCTAssertEqual(parsed.mismatched, [])
        let (curves, hidden) = try XCTUnwrap(ZendureAppAPI.combinedDay(day, devices: [(parsed, 1), (parsed, 1)]))
        XCTAssertEqual(hidden, [])
        XCTAssertEqual(curves.solar.means[12 * 12], 600)
        XCTAssertEqual(curves.battery.means[12 * 12], -400)
        XCTAssertEqual(curves.battery.means[21 * 12], 240)
        XCTAssertEqual(curves.home.means[21 * 12], 240)
        XCTAssertEqual(curves.soc.means[0], 50)
        XCTAssertEqual(curves.solarWh, 2400)
        XCTAssertEqual(curves.chargedWh, 1600)
        XCTAssertEqual(curves.dischargedWh, 960)
        XCTAssertTrue(curves.grid.isEmpty)
        let totals = DayTotals(curves: curves)
        XCTAssertNil(totals.gridWh)
        XCTAssertNil(totals.selfSufficiency, "jamais 100 % faute de compteur")
        XCTAssertFalse(totals.measured(now: .now).isPartial)
    }

    /// Avant la mise en service, ou plus tard dans la journée : 0 W et niveau 0.
    func testMinutesWithoutLevelAreHoles() throws {
        let parsed = try ZendureAppAPI.parseDay(energy: energy(), level: level(from: 720))
        let curves = try XCTUnwrap(ZendureAppAPI.combinedDay(day, devices: [(parsed, 1)])).curves
        XCTAssertNil(curves.solar.means[11 * 12])
        XCTAssertNil(curves.home.means[0])
        XCTAssertEqual(curves.solar.means[12 * 12], 300)
        XCTAssertEqual(curves.solarWh, 1200, "le total de Zendure reste entier")
    }

    /// Un appareil muet une partie du jour : pas de somme partielle.
    func testCombinedDayNeedsEveryMeasuredDevice() throws {
        let full = try ZendureAppAPI.parseDay(energy: energy(), level: level())
        let late = try ZendureAppAPI.parseDay(energy: energy(), level: level(from: 720))
        let meter = try ZendureAppAPI.parseDay(energy: json(["solar": 0, "home": 0, "data": [String: Any]()]), level: json(["energyVos": [Any]()]))
        XCTAssertFalse(meter.isMeasured)
        let curves = try XCTUnwrap(ZendureAppAPI.combinedDay(day, devices: [(full, 1), (late, 1), (meter, 0)])).curves
        XCTAssertNil(curves.solar.means[11 * 12])
        XCTAssertEqual(curves.solar.means[12 * 12], 600)
        XCTAssertNil(ZendureAppAPI.combinedDay(day, devices: [(meter, 0)]))
    }

    /// Modèle dont les séries ont un autre sens : le total reste, la courbe non.
    func testCurveThatContradictsItsTotalIsHidden() throws {
        let parsed = try ZendureAppAPI.parseDay(energy: energy(solarWh: 1500), level: level())
        XCTAssertEqual(parsed.mismatched, [.solar])
        let (curves, hidden) = try XCTUnwrap(ZendureAppAPI.combinedDay(day, devices: [(parsed, 1)]))
        XCTAssertEqual(hidden, [.solar])
        XCTAssertTrue(curves.solar.isEmpty)
        XCTAssertFalse(curves.home.isEmpty)
        XCTAssertEqual(curves.solarWh, 1500)
        XCTAssertEqual(try ZendureAppAPI.parseDay(energy: energy(solarWh: 1240), level: level()).mismatched, [], "3 % d'écart")
    }

    /// Fin de l'heure d'été : l'heure répétée est moyennée sans fausser le total.
    func testRepeatedHour() throws {
        let doubled = entries(value: { _ in 60 }) + entries(120..<180, value: { _ in 120 })
        let data = json(["solar": 0, "home": 1560, "batteryOutput": 0, "batteryInput": 0, "data": ["3": doubled]])
        let parsed = try ZendureAppAPI.parseDay(energy: data, level: level())
        XCTAssertEqual(parsed.mismatched, [])
        XCTAssertEqual(parsed.supplied[150], 90)
        XCTAssertEqual(parsed.supplied[60], 60)
    }

    // MARK: - Totaux par jour

    func testDailyTotals() throws {
        func days(_ values: [Double]) -> [[String: Any]] {
            values.enumerated().map { ["dateTime": String(format: "2026-06-%02d", $0.offset + 1), "data": $0.element] }
        }
        let energy = json(["type": 1, "data": ["1": days([10, 0, 30]), "5": days([10, 0, 30]), "14": days([10, 0, 30]),
                                              "2": days([5, 0, 6]), "3": days([20, 0, 40]), "4": days([7, 0, 8]), "6": unused]])
        let one = try ZendureAppAPI.parseDailyTotals(energy: energy, levels: json(["energyVos": days([60, 0, 55])]))
        XCTAssertEqual(one.keys.sorted(), ["2026-06-01", "2026-06-03"], "un jour sans niveau n'est pas un zéro mesuré")
        let totals = ZendureAppAPI.combinedTotals([one, one.filter { $0.key == "2026-06-01" }, [:]])
        XCTAssertEqual(totals.map(\.day), ["2026-06-01", "2026-06-03"])
        XCTAssertEqual(totals[0].solarWh, 60)
        XCTAssertEqual(totals[0].chargedWh, 14)
        XCTAssertEqual(totals[0].dischargedWh, 10)
        XCTAssertEqual(totals[1].homeWh, 40)
        XCTAssertNil(totals[0].gridWh)
        XCTAssertNil(totals[0].selfSufficiency)
    }

    func testRefusedAndUnexpectedAnswers() {
        let refused = Data(#"{"code":401,"success":false,"data":null,"msg":"non"}"#.utf8)
        XCTAssertThrowsError(try ZendureAppAPI.parseDetail(refused)) { XCTAssertEqual(($0 as? ZendureAppAPI.APIError)?.isUnauthorized, true) }
        XCTAssertThrowsError(try ZendureAppAPI.parseDay(energy: energy(), level: refused))
        XCTAssertThrowsError(try ZendureAppAPI.parseDailyTotals(energy: Data("<html>".utf8), levels: refused)) {
            XCTAssertEqual($0 as? ZendureAppAPI.APIError, .unreadable)
        }
    }
}
