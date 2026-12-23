import Foundation
import ZendureCore

/// Lecture du Smart CT, en direct ou par Home Assistant.
extension Monitor {
    // MARK: - Smart CT

    /// Interroge le Smart CT (best effort), en direct ou via Home Assistant
    /// selon `ctSource` : succès → mesure fraîche, échec → nil, pour que
    /// l'interface ne présente jamais une mesure figée comme un flux réel.
    func refreshSmartCT() async {
        guard ctConfigured else {
            ctReport = nil
            return
        }
        let source = ctSource, host = ctHost, url = homeAssistantURL, entity = homeAssistantCTEntity
        let result = await fetchSmartCT(source: source, host: host, haURL: url, haEntity: entity,
                                        haToken: homeAssistantToken)
        // Réglages changés pendant la requête : la réponse décrit l'ancienne source.
        guard source == ctSource, host == ctHost, url == homeAssistantURL, entity == homeAssistantCTEntity else {
            ctReport = nil
            return
        }
        switch result {
        case .success(let report): ctReport = report
        case .failure: ctReport = nil
        }
    }

    /// Sonde one-shot des réglages (« Tester ») pour le Smart CT en direct.
    func testSmartCT(host: String) async -> Result<CTReport, Error> {
        await fetchSmartCT(source: .direct, host: host, haURL: "", haEntity: "", haToken: nil)
    }

    /// Sonde one-shot des réglages pour le Smart CT lu via Home Assistant.
    /// `token` : jeton saisi mais pas encore enregistré ; à défaut, celui du trousseau.
    func testSmartCTViaHomeAssistant(url: String, entity: String, token: String? = nil) async -> Result<CTReport, Error> {
        let typed = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = (typed?.isEmpty == false) ? typed : homeAssistantToken
        return await fetchSmartCT(source: .homeAssistant, host: "", haURL: url, haEntity: entity, haToken: effective)
    }

    private func fetchSmartCT(source: SmartCTSource, host: String, haURL: String,
                              haEntity: String, haToken: String?) async -> Result<CTReport, Error> {
        do {
            switch source {
            case .direct:
                let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, let url = URL(string: "http://\(trimmed)/properties/report") else {
                    throw ZendureError.noHost
                }
                let (data, response) = try await transport.data(from: url)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    throw ZendureError.badResponse(http.statusCode)
                }
                return .success(try SmartCTParser.parse(data, at: now()))
            case .homeAssistant:
                guard HomeAssistantCT.normalizedBaseURL(haURL) != nil else { throw ZendureError.invalidHomeAssistantURL }
                guard HomeAssistantCT.normalizedEntity(haEntity) != nil else { throw ZendureError.invalidHomeAssistantEntity }
                guard let token = haToken, !token.isEmpty else { throw ZendureError.noHomeAssistantToken }
                guard let request = HomeAssistantCT.request(baseURL: haURL, entity: haEntity, token: token) else {
                    throw ZendureError.invalidHomeAssistantURL
                }
                let (data, response) = try await transport.dataWithoutRedirects(for: request)
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    switch http.statusCode {
                    case 401: throw ZendureError.homeAssistantUnauthorized
                    case 300..<400: throw ZendureError.homeAssistantRedirect
                    default: throw ZendureError.badResponse(http.statusCode)
                    }
                }
                return .success(try HomeAssistantCT.parse(data, at: now()))
            }
        } catch {
            return .failure(error)
        }
    }

    /// Enregistre (ou efface, si vide) le jeton Home Assistant dans le trousseau.
    func saveHomeAssistantToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            credentials.delete(account: KeychainHelper.homeAssistantTokenAccount)
            homeAssistantToken = nil
        } else {
            credentials.save(trimmed, account: KeychainHelper.homeAssistantTokenAccount)
            homeAssistantToken = trimmed
        }
        hasHomeAssistantToken = homeAssistantToken != nil
    }

    func loadHomeAssistantToken() -> String? {
        homeAssistantToken
    }
}
