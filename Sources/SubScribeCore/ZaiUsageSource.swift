import Foundation
import Security

/// Storage for the user's GLM Coding Plan API key. Item is created by SubScribe
/// itself, so reads never trigger Keychain permission prompts.
public enum ZaiKeyStore {
    static let service = "SubScribe-zai-api-key"

    public static func load() -> String? {
        if let data = try? Keychain.read(service: service),
           let key = String(data: data, encoding: .utf8), !key.isEmpty {
            return key
        }
        // Legacy item from before the SubScribe rename; migrate on first read.
        guard let data = try? Keychain.read(service: "Usager-zai-api-key"),
              let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { return nil }
        save(key)
        return key
    }

    public static func save(_ key: String) {
        _ = Keychain.write(service: service, data: Data(key.utf8))
    }

    public static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// One-shot wire diagnostics; never prints the key.
public enum ZaiDiagnostics {
    /// Dumps the quota response structure (status + shape) for the stored key.
    public static func quotaShape() async -> String {
        guard let key = ZaiKeyStore.load(), !key.isEmpty else {
            return "no Z.ai key stored"
        }
        // Note: numbers (unit, percentage, reset times) are printed; the key never is.
        do {
            let resp = try await SimpleHTTP.request(method: "GET", url: URL(string: "https://api.z.ai/api/monitor/usage/quota/limit")!, headers: [
                "authorization": key,
                "Accept": "application/json",
            ])
            var out = "status \(resp.status)"
            guard let obj = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any],
                  let payload = obj["data"] as? [String: Any],
                  let limits = payload["limits"] as? [[String: Any]]
            else {
                return out + "\n(unparseable: \(ClaudeCredentialInspector.shape(of: resp.data)))"
            }
            out += "\nlevel: \(payload["level"] as? String ?? "?")"
            for limit in limits {
                let fields = ["type", "unit", "number", "percentage", "usage", "remaining", "currentValue", "nextResetTime"]
                    .map { name -> String in
                        guard let v = limit[name] else { return "\(name): —" }
                        return "\(name): \(v)"
                    }
                    .joined(separator: " · ")
                out += "\nlimit { \(fields) }"
            }
            return out
        } catch {
            return "transport error: \(error)"
        }
    }
}

/// Z.ai GLM Coding Plan usage via the quota endpoint (see zai-org/ZCode docs):
/// `TOKENS_LIMIT unit=3` → 5-hour Session Window, `unit=6` → Weekly Window
/// (absent for some accounts → skipped, per the missing-window rule).
public actor ZaiUsageSource: ProviderSource {
    public let id = "zai"
    public let name = "Z.ai"

    private let usageURL = URL(string: "https://api.z.ai/api/monitor/usage/quota/limit")!
    /// Plan level from the last successful quota response ("pro", …).
    private var lastLevel: String?

    public init() {}

    public func accountIdentity() async -> AccountIdentity? {
        lastLevel.map { AccountIdentity(email: nil, plan: $0) }
    }

    public func fetch() async throws -> [WindowSnapshot] {
        guard let key = ZaiKeyStore.load(), !key.isEmpty else { throw ProviderError.signedOut }
        return try await fetch(with: key)
    }

    /// Pings the quota endpoint with a candidate key WITHOUT storing it —
    /// the Save flow only persists keys the API accepts.
    public func validate(_ candidate: String) async throws {
        _ = try await fetch(with: candidate)
    }

    private func fetch(with key: String) async throws -> [WindowSnapshot] {
        // Z.ai's current contract sends the raw key with no Bearer prefix; older
        // clients documented Bearer. Try raw, fall back to Bearer once.
        var resp = try await requestUsage(key: key, bearer: false)
        if resp.status == 401 || resp.status == 403 {
            resp = try await requestUsage(key: key, bearer: true)
        }
        guard resp.status == 200 else {
            if resp.status == 429 {
                throw ProviderError.rateLimited(retryAfter: SimpleHTTP.retryAfter(resp.headers))
            }
            throw ProviderError.http(resp.status, resp.bodySnippet)
        }
        lastLevel = (try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any])
            .flatMap { $0["data"] as? [String: Any] }?
            .flatMap { $0["level"] as? String }
        return try Self.parseUsage(resp.data, fetchedAt: Date())
    }

    private func requestUsage(key: String, bearer: Bool) async throws -> HTTPResponse {
        try await SimpleHTTP.request(method: "GET", url: usageURL, headers: [
            "authorization": bearer ? "Bearer \(key)" : key,
            "Accept": "application/json",
        ])
    }

    static func parseUsage(_ data: Data, fetchedAt: Date) throws -> [WindowSnapshot] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = obj["data"] as? [String: Any],
              let limits = payload["limits"] as? [[String: Any]]
        else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
                .flatMap { $0["msg"] as? String }
            throw ProviderError.parse(msg ?? "quota response is not JSON")
        }
        var windows: [WindowSnapshot] = []
        for limit in limits {
            guard let type = limit["type"] as? String, type == "TOKENS_LIMIT",
                  let unit = JSONNum.double(limit["unit"])
            else { continue }
            let kind: WindowKind
            switch Int(unit) {
            case 3: kind = .session
            case 6: kind = .weekly
            default: continue
            }
            let resetsAt = JSONNum.double(limit["nextResetTime"])
                .map { Date(timeIntervalSince1970: $0 / 1000) }
            windows.append(WindowSnapshot(
                kind: kind,
                utilization: JSONNum.double(limit["percentage"]) ?? 0,
                resetsAt: resetsAt,
                windowSeconds: kind == .session ? 5 * 3600 : 7 * 86400,
                fetchedAt: fetchedAt
            ))
        }
        guard !windows.isEmpty else {
            throw ProviderError.parse("no coding-plan windows in response (plan inactive?)")
        }
        return windows
    }
}
