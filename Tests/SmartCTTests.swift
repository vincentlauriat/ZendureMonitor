import XCTest

final class SmartCTTests: XCTestCase {
    func testParseRealPayload() throws {
        // Payload réel du SmartMeter3CT (relevé du 2026-08-09).
        let json = """
        {"timestamp": 1786270830, "messageId": 213, "deviceId": "61u1m6E3",
         "a_aprt_power": 0, "b_aprt_power": 0, "c_aprt_power": 2089,
         "total_power": 2089}
        """
        let report = try SmartCTParser.parse(Data(json.utf8))
        XCTAssertEqual(report.totalPower, 2089)
        XCTAssertEqual(report.phases, [0, 0, 2089])
        XCTAssertEqual(report.deviceId, "61u1m6E3")
    }

    func testParseTotalFallsBackToPhaseSum() throws {
        let json = """
        {"a_aprt_power": 100, "b_aprt_power": "200", "c_aprt_power": 50}
        """
        let report = try SmartCTParser.parse(Data(json.utf8))
        XCTAssertEqual(report.totalPower, 350)
    }

    func testParseRejectsPayloadWithoutPower() {
        XCTAssertThrowsError(try SmartCTParser.parse(Data("{\"messageId\": 1}".utf8)))
        XCTAssertThrowsError(try SmartCTParser.parse(Data("[]".utf8)))
    }
}

final class HomeAssistantCTTests: XCTestCase {
    func testParseHomeAssistantState() throws {
        let json = """
        {"entity_id": "sensor.smart_ct_reseau", "state": "-286",
         "attributes": {"unit_of_measurement": "W", "device_class": "power"}}
        """
        let report = try HomeAssistantCT.parse(Data(json.utf8))
        XCTAssertEqual(report.totalPower, -286)
        XCTAssertEqual(report.phases, [])
    }

    func testParseConvertsKilowatts() throws {
        let json = #"{"state": "1.25", "attributes": {"unit_of_measurement": "kW"}}"#
        XCTAssertEqual(try HomeAssistantCT.parse(Data(json.utf8)).totalPower, 1250)
    }

    func testParseRejectsUnavailableAndForeignUnits() {
        for json in [#"{"state": "unavailable", "attributes": {}}"#,
                     #"{"state": "unknown"}"#,
                     #"{"state": "12", "attributes": {"unit_of_measurement": "A"}}"#,
                     #"{"attributes": {}}"#] {
            XCTAssertThrowsError(try HomeAssistantCT.parse(Data(json.utf8)), json)
        }
    }

    func testRequestCarriesBearerTokenAndTrimsSlash() throws {
        let request = try XCTUnwrap(HomeAssistantCT.request(baseURL: " http://ha.local:8123/ ",
                                                            entity: "sensor.smart_ct_reseau",
                                                            token: "abc"))
        XCTAssertEqual(request.url?.absoluteString, "http://ha.local:8123/api/states/sensor.smart_ct_reseau")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
    }

    func testRequestRejectsBadInput() {
        XCTAssertNil(HomeAssistantCT.request(baseURL: "", entity: "sensor.x", token: "t"))
        XCTAssertNil(HomeAssistantCT.request(baseURL: "http://ha:8123", entity: "sensor.x", token: " "))
        XCTAssertNil(HomeAssistantCT.request(baseURL: "http://ha:8123", entity: "../config", token: "t"))
        XCTAssertNil(HomeAssistantCT.request(baseURL: "ftp://ha", entity: "sensor.x", token: "t"))
    }

    func testParseUsesHomeAssistantTimestampAndRejectsStaleReadings() throws {
        let now = try XCTUnwrap(HomeAssistantCT.parseTimestamp("2026-12-16T16:20:34+00:00"))
        let fresh = #"{"state": "5", "attributes": {"unit_of_measurement": "W"}, "last_reported": "2026-12-16T16:20:30.123456+00:00", "last_updated": "2026-12-16T10:00:00+00:00"}"#
        let report = try HomeAssistantCT.parse(Data(fresh.utf8), at: now)
        XCTAssertEqual(report.updatedAt.timeIntervalSince(now), -3.877, accuracy: 0.01)

        let stale = #"{"state": "5", "attributes": {"unit_of_measurement": "W"}, "last_reported": "2026-12-16T16:10:00+00:00"}"#
        XCTAssertThrowsError(try HomeAssistantCT.parse(Data(stale.utf8), at: now)) {
            guard case ZendureError.homeAssistantStale = $0 else { return XCTFail("\($0)") }
        }
        let garbled = #"{"state": "5", "last_reported": "yesterday"}"#
        XCTAssertThrowsError(try HomeAssistantCT.parse(Data(garbled.utf8), at: now))
    }

    func testNormalisationOfEntityAndSchemelessURL() throws {
        let request = try XCTUnwrap(HomeAssistantCT.request(baseURL: "homeassistant.local:8123",
                                                            entity: " Sensor.Smart_CT_Reseau ", token: "t"))
        XCTAssertEqual(request.url?.absoluteString, "http://homeassistant.local:8123/api/states/sensor.smart_ct_reseau")
        XCTAssertNil(HomeAssistantCT.normalizedBaseURL("http://"))
    }

    func testNoRedirectDelegateRefusesRedirects() async {
        let response = HTTPURLResponse(url: URL(string: "https://ha.example")!, statusCode: 302,
                                       httpVersion: nil, headerFields: ["Location": "https://evil.example"])!
        let next = await NoRedirectDelegate().urlSession(URLSession.shared,
                                                         task: URLSession.shared.dataTask(with: URL(string: "https://ha.example")!),
                                                         willPerformHTTPRedirection: response,
                                                         newRequest: URLRequest(url: URL(string: "https://evil.example")!))
        XCTAssertNil(next)
    }
}
