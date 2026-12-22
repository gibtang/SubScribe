import Foundation
import Security

/// Paste-a-key storage for providers that have no local sign-in to borrow
/// (OpenRouter, DataForSEO, …). Items are created by SubScribe itself.
public enum APIKeyStore {
    /// Named accounts for one provider ("company", "personal"); the unnamed
    /// one keeps its pre-instance service so existing keys survive.
    private static func service(_ providerID: String, _ instance: String) -> String {
        instance == "default"
            ? "SubScribe-key-\(providerID)"
            : "SubScribe-key-\(providerID)@\(instance)"
    }

    public static func load(_ providerID: String, instance: String = "default") -> String? {
        guard let data = try? Keychain.read(service: service(providerID, instance)),
              let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { return nil }
        return key
    }

    public static func save(_ providerID: String, instance: String = "default", _ key: String) {
        _ = Keychain.write(service: service(providerID, instance), data: Data(key.utf8))
    }

    public static func exists(_ providerID: String, instance: String = "default") -> Bool {
        Keychain.exists(service: service(providerID, instance))
    }

    // MARK: - Instance registry

    private static func registryKey(_ providerID: String) -> String {
        "subscribe.keyinstances.\(providerID)"
    }

    public static func instances(of providerID: String) -> [String] {
        UserDefaults.standard.stringArray(forKey: registryKey(providerID)) ?? []
    }

    public static func addInstance(_ providerID: String, _ name: String) {
        var list = instances(of: providerID)
        guard !list.contains(name) else { return }
        list.append(name)
        UserDefaults.standard.set(list, forKey: registryKey(providerID))
    }

    public static func removeInstance(_ providerID: String, _ name: String) {
        var list = instances(of: providerID)
        list.removeAll { $0 == name }
        UserDefaults.standard.set(list, forKey: registryKey(providerID))
    }

    /// Moves an instance's key and registry entry — used to auto-name a
    /// placeholder once the key's identity is learned. No-op on any
    /// mismatch (missing key, name collision, reserved "default").
    public static func renameInstance(_ providerID: String, from: String, to: String) {
        guard from != to,
              !to.isEmpty, to != "default",
              !instances(of: providerID).contains(to),
              let key = load(providerID, instance: from)
        else { return }
        save(providerID, instance: to, key)
        Keychain.delete(service: service(providerID, from))
        var list = instances(of: providerID)
        if let index = list.firstIndex(of: from) {
            list[index] = to
        } else {
            list.append(to)
        }
        UserDefaults.standard.set(list, forKey: registryKey(providerID))
    }

    /// Lowercases and slugifies an auto-derived instance name (key label,
    /// account login); keeps dots/ats/underscores so emails stay readable.
    public static func slug(_ raw: String) -> String? {
        let cleaned = raw.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
        return cleaned.isEmpty ? nil : cleaned
    }

}

/// OpenRouter credits: pay-as-you-go balance with an optional auto-recharge
/// total. Key pasted by the user (sk-or-v1-…), stored via APIKeyStore.
public actor OpenRouterUsageSource: ProviderSource {
    public let id: String
    public let name: String
    private let instance: String

    public init(instance: String = "default") {
        self.instance = instance
        id = instance == "default" ? "openrouter" : "openrouter.\(instance)"
        name = instance == "default" ? "OpenRouter" : "OpenRouter · \(instance.capitalized)"
    }

    public func fetch() async throws -> [WindowSnapshot] {
        // Credit provider: no time windows exist; see fetchCredits().
        throw ProviderError.signedOut
    }

    /// The key's own label from the OpenRouter dashboard ("default" when it
    /// was never named). Best-effort: any failure just means no auto-name.
    public func keyLabel(key override: String? = nil) async -> String? {
        let key = override ?? APIKeyStore.load("openrouter", instance: instance)
        guard let key, !key.isEmpty else { return nil }
        guard let resp = try? await SimpleHTTP.request(
            method: "GET",
            url: URL(string: "https://openrouter.ai/api/v1/key")!,
            headers: ["Authorization": "Bearer \(key)", "Accept": "application/json"]
        ), resp.status == 200,
            let obj = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any]
        else { return nil }
        let data = (obj["data"] as? [String: Any]) ?? obj
        return data["label"] as? String
    }
    /// `key` override lets the setup flow validate a candidate before storing.
    public func fetchCredits(key override: String? = nil) async throws -> CreditBalance? {
        let key = override ?? APIKeyStore.load("openrouter", instance: instance)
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
    /// No label API exists; the login half of the credential is the account
    /// identity and the natural auto-name.
    public static func loginName(ofCredential credential: String) -> String? {
        guard let login = credential.split(separator: ":", maxSplits: 1).first,
              !login.isEmpty
        else { return nil }
        return String(login)
    }
    public let id: String
    public let name: String
    private let instance: String

    public init(instance: String = "default") {
        self.instance = instance
        id = instance == "default" ? "dataforseo" : "dataforseo.\(instance)"
        name = instance == "default" ? "DataForSEO" : "DataForSEO · \(instance.capitalized)"
    }

    public func fetch() async throws -> [WindowSnapshot] {
        throw ProviderError.signedOut
    }

    /// `key` override ("login:password") validates a candidate before storing.
    public func fetchCredits(key override: String? = nil) async throws -> CreditBalance? {
        let credential = override ?? APIKeyStore.load("dataforseo", instance: instance)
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
