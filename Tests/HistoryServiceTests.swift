import XCTest
import ZendureCore

/// Service d'historique du compte Zendure : réseau, trousseau, cache et heure factices.
@MainActor
final class HistoryServiceTests: XCTestCase {
    private final class Server {
        var requests: [URLRequest] = []
        var logins = 0
        /// Jetons refusés, et connexion refusée.
        var refusedTokens: Set<String> = []
        var refusesLogin = false
        /// Jour dont la lecture échoue (coupure réseau).
        var failingDay: String?
        var cache: [String: [EnergyDay]] = [:]

        func answer(_ request: URLRequest) throws -> (Data, URLResponse) {
            requests.append(request)
            let url = request.url!
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
            func reply(_ json: String) -> (Data, URLResponse) {
                (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
            let refusal = reply(#"{"code":401,"success":false,"data":null,"msg":"refus"}"#)
            if url.path.hasSuffix("auth/app/token") {
                logins += 1
                if refusesLogin { return refusal }
                return reply(#"{"code":200,"success":true,"data":{"accessToken":"jeton-\#(logins)","serverNodeUrl":"https://node.zendure.tech/eu"}}"#)
            }
            let token = (request.value(forHTTPHeaderField: "Blade-Auth") ?? "").replacingOccurrences(of: "bearer ", with: "")
            if refusedTokens.contains(token) { return refusal }
            if url.path.hasSuffix("queryDeviceListByConsumerId") {
                return reply(#"{"code":200,"success":true,"data":[{"id":1,"snNumber":"SN","name":"Hub"}]}"#)
            }
            if let failingDay, body["beginDate"] as? String == failingDay { throw URLError(.timedOut) }
            return reply(#"{"code":200,"success":true,"data":{"solar":1500,"type":1}}"#)
        }

        var days: [String] {
            requests.compactMap { request in
                let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
                return (body?["beginDate"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            }
        }
    }

    private let server = Server()
    private var secrets = [HistoryService.accountKeychainKey: "a@b.c", HistoryService.passwordKeychainKey: "mot-de-passe"]
    private var now = DayKey.date(from: "2026-12-25")!.addingTimeInterval(12 * 3600)

    private func makeService() -> HistoryService {
        let server = server
        return HistoryService(dependencies: .init(
            data: { try server.answer($0) },
            secret: { [secrets] in secrets[$0] },
            loadCache: { server.cache[$0] ?? [] },
            saveCache: { server.cache[$1] = $0 },
            now: { [unowned self] in now }))
    }

    /// Le cache d'une ancienne version est relu une fois ; ensuite, seul le jour en cours l'est.
    func testOldCacheIsReadAgainOnce() async {
        server.cache["1"] = [EnergyDay(date: "2026-12-24", fields: ["solar": 10])]
        let service = makeService()
        await service.load(rangeDays: 3)
        XCTAssertEqual(service.phase, .idle)
        XCTAssertEqual(server.days, ["2026-12-23", "2026-12-24", "2026-12-25"])
        XCTAssertEqual(server.cache["1"]?.first { $0.date == "2026-12-24" }?.fields["solar"], 1500)

        server.requests = []
        await service.load(rangeDays: 3)
        XCTAssertEqual(server.days, ["2026-12-25"])

        now += 86_400
        server.requests = []
        await service.load(rangeDays: 3)
        XCTAssertEqual(server.days, ["2026-12-25", "2026-12-26"], "lu avant sa fin, le 25 est relu")
    }

    func testDaysReadBeforeAnErrorAreKept() async {
        server.failingDay = "2026-12-25"
        let service = makeService()
        await service.load(rangeDays: 3)
        guard case .failed = service.phase else { return XCTFail("\(service.phase)") }
        XCTAssertEqual(server.cache["1"]?.map(\.date), ["2026-12-23", "2026-12-24"])
    }

    func testExpiredTokenIsRenewedOnce() async {
        let service = makeService()
        await service.load(rangeDays: 1)
        server.refusedTokens = ["jeton-1"]
        await service.load(rangeDays: 1)
        XCTAssertEqual(service.phase, .idle)
        XCTAssertEqual(server.logins, 2)

        server.refusedTokens = ["jeton-2", "jeton-3"]
        await service.load(rangeDays: 1)
        guard case .failed = service.phase else { return XCTFail("\(service.phase)") }
        XCTAssertEqual(server.logins, 3, "une seule reconnexion")
    }

    /// Des identifiants refusés ne sont envoyés qu'une fois par demande.
    func testRefusedLoginIsNotRetried() async {
        server.refusesLogin = true
        let service = makeService()
        await service.load(rangeDays: 1)
        guard case .failed = service.phase else { return XCTFail("\(service.phase)") }
        XCTAssertEqual(server.logins, 1)
    }

    func testJournalNeverHoldsSecrets() async {
        let service = makeService()
        await service.load(rangeDays: 1)
        let journal = service.exchanges.map { $0.requestBody + $0.responseBody }.joined()
        XCTAssertFalse(journal.isEmpty)
        XCTAssertFalse(journal.contains("mot-de-passe"))
        XCTAssertFalse(journal.contains("jeton-1"))
    }

    /// Une Cloud Key qui désigne un autre serveur ne reçoit pas les identifiants.
    func testCredentialsOnlyGoToZendure() async {
        secrets[KeychainHelper.cloudKeyAccount] = Data("https://example.com/eu.CLE".utf8).base64EncodedString()
        await makeService().load(rangeDays: 1)
        XCTAssertFalse(server.requests.isEmpty)
        XCTAssertTrue(server.requests.allSatisfy { $0.url.map(ZendureAppAPI.isTrusted) == true })
    }
}
