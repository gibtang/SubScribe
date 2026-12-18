import Foundation
import Security

/// Paste-a-key storage for providers that have no local sign-in to borrow
/// (OpenRouter, DataForSEO, …). Items are created by SubScribe itself.
public enum APIKeyStore {
    private static func service(_ providerID: String) -> String {
        "SubScribe-key-\(providerID)"
    }

    public static func load(_ providerID: String) -> String? {
        guard let data = try? Keychain.read(service: service(providerID)),
              let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { return nil }
        return key
    }

    public static func save(_ providerID: String, _ key: String) {
        _ = Keychain.write(service: service(providerID), data: Data(key.utf8))
    }

    public static func exists(_ providerID: String) -> Bool {
        Keychain.exists(service: service(providerID))
    }
}

/// OpenRouter credits: pay-as-you-go balance with an optional auto-recharge
/// total. Key pasted by the user (sk-or-v1-…), stored via APIKeyStore.
public actor OpenRouterUsageSource: ProviderSource {
    public let id = "openrouter"
    public let name = "OpenRouter"

    public init() {}

    public func fetch() async throws -> [WindowSnapshot] {
        // Credit provider: no time windows exist; see fetchCredits().
        throw ProviderError.signedOut
    }

    /// `key` override lets the setup flow validate a candidate before storing.
    public func fetchCredits(key override: String? = nil) async throws -> CreditBalance? {
        let key = override ?? APIKeyStore.load(id)
        guard let key, !key.isEmpty else { throw ProviderError.signedOut }
        let resp = try await SimpleHTTP.request(
            method: "GET",
            url: URL(string: "https://openrouter.ai/api/v1/credits")!,
            headers: ["Authorization": "Bearer \(key)", "Accept": "application/json"]
        )
        guard resp.status == 200 else {
            if resp.status == 401 || resp.status == 403 {
                throw ProviderError.credential("key rejected — check your OpenRouter key")
            }
            if resp.status == 429 {
                throw ProviderError.rateLimited(retryAfter: SimpleHTTP.retryAfter(resp.headers))
            }
            throw ProviderError.http(resp.status, resp.bodySnippet)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any],
              let data = obj["data"] as? [String: Any],
              let usage = JSONNum.double(data["total_usage"])
        else {
            throw ProviderError.parse("credits response is not JSON")
        }
        return CreditBalance(used: usage, total: JSONNum.double(data["total_credits"]))
    }
}

/// DataForSEO funds: prepaid balance for API tasks. Credential is
/// "login:password" (Basic auth), pasted by the user, stored via APIKeyStore.
public actor DataForSEOUsageSource: ProviderSource {
    public let id = "dataforseo"
    public let name = "DataForSEO"

    public init() {}

    public func fetch() async throws -> [WindowSnapshot] {
        throw ProviderError.signedOut
    }

    /// `key` override ("login:password") validates a candidate before storing.
    public func fetchCredits(key override: String? = nil) async throws -> CreditBalance? {
        let credential = override ?? APIKeyStore.load(id)
        guard let credential, !credential.isEmpty else { throw ProviderError.signedOut }
        // Basic auth over "login:password" as pasted.
        let basic = Data(credential.utf8).base64EncodedString()
        let resp = try await SimpleHTTP.request(
            method: "GET",
            url: URL(string: "https://api.dataforseo.com/v3/appendix/user_data")!,
            headers: ["Authorization": "Basic \(basic)", "Accept": "application/json"]
        )
        guard resp.status == 200 else {
            if resp.status == 401 || resp.status == 403 {
                throw ProviderError.credential("login rejected — check your DataForSEO login:password")
            }
            if resp.status == 429 {
                throw ProviderError.rateLimited(retryAfter: SimpleHTTP.retryAfter(resp.headers))
            }
            throw ProviderError.http(resp.status, resp.bodySnippet)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any],
              let data = obj["data"] as? [String: Any],
              let money = data["money"] as? [String: Any],
              let balance = JSONNum.double(money["balance"])
        else {
            throw ProviderError.parse("user_data response is not JSON")
        }
        let total = JSONNum.double(money["total"])
        // Without a recorded total the balance itself is the figure to show.
        let used = total.map { max($0 - balance, 0) } ?? balance
        return CreditBalance(used: used, total: total)
    }
}
