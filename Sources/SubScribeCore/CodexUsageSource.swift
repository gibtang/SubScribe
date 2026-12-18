import Foundation

/// Codex usage via the ChatGPT backend usage endpoint, tokens from ~/.codex/auth.json.
public actor CodexUsageSource: ProviderSource {
    public let id = "codex"
    public let name = "Codex"

    private static let usageURL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!
    private static let tokenURL = URL(string: "https://auth.openai.com/oauth/token")!
    /// Codex CLI's public OAuth client id (public identifier, not a secret).
    private static let clientID = "app_EMoamEEZ73f0CkXaXp7hrann"

    public init() {}

    /// Email + plan from the id_token's claims (same JWT the CLI carries).
    public func accountIdentity() async -> AccountIdentity? {
        guard let idToken = CodexAuth.load()?.idToken,
              let claims = JWT.payload(idToken)
        else { return nil }
        let auth = claims["https://api.openai.com/auth"] as? [String: Any]
        return AccountIdentity(
            email: claims["email"] as? String,
            plan: auth?["chatgpt_plan_type"] as? String
        )
    }

    public func fetch() async throws -> [WindowSnapshot] {
        guard let auth = CodexAuth.load() else { throw ProviderError.signedOut }
        var resp = try await Self.requestUsage(auth)
        if resp.status == 401 {
            if let refreshed = try? await Self.refreshTokens(auth) {
                refreshed.persist(access: refreshed.accessToken, refresh: refreshed.refreshToken, idToken: refreshed.idToken)
                resp = try await Self.requestUsage(refreshed)
            }
        }
        guard resp.status == 200 else {
            if resp.status == 429 {
                throw ProviderError.rateLimited(retryAfter: SimpleHTTP.retryAfter(resp.headers))
            }
            throw ProviderError.http(resp.status, resp.bodySnippet)
        }
        return try Self.parseUsage(resp.data, fetchedAt: Date())
    }

    static func requestUsage(_ auth: CodexAuth) async throws -> HTTPResponse {
        var headers: [String: String] = [
            "Authorization": "Bearer \(auth.accessToken)",
            "Accept": "application/json",
            "originator": "Codex Desktop",
        ]
        if let accountID = auth.accountID {
            headers["chatgpt-account-id"] = accountID
        }
        return try await SimpleHTTP.request(method: "GET", url: Self.usageURL, headers: headers)
    }

    /// OpenAI's refresh endpoint takes a JSON body (not form-encoded) and returns
    /// no expires_in. Rotation is persisted by the caller (live: auth.json;
    /// snapshots: their own Keychain item).
    static func refreshTokens(_ auth: CodexAuth) async throws -> CodexAuth {
        guard let refreshToken = auth.refreshToken else { throw ProviderError.signedOut }
        let body = try JSONSerialization.data(withJSONObject: [
            "client_id": Self.clientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
        ])
        let resp = try await SimpleHTTP.request(method: "POST", url: Self.tokenURL, headers: [
            "Content-Type": "application/json",
            "Accept": "application/json",
        ], body: body)
        guard resp.status == 200,
              let obj = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any],
              let access = obj["access_token"] as? String
        else {
            throw ProviderError.http(resp.status, "token refresh failed \(resp.bodySnippet)")
        }
        let newRefresh = obj["refresh_token"] as? String ?? refreshToken
        let newID = obj["id_token"] as? String ?? auth.idToken
        return CodexAuth(
            accessToken: access,
            accountID: auth.accountID,
            refreshToken: newRefresh,
            idToken: newID,
            fileURL: auth.fileURL,
            raw: auth.raw
        )
    }

    static func parseUsage(_ data: Data, fetchedAt: Date) throws -> [WindowSnapshot] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProviderError.parse("usage response is not JSON")
        }
        let rateLimit = obj["rate_limit"] as? [String: Any]
        var windows: [WindowSnapshot] = []
        for (key, kind) in [("primary_window", WindowKind.session), ("secondary_window", WindowKind.weekly)] {
            guard let w = rateLimit?[key] as? [String: Any],
                  let used = JSONNum.double(w["used_percent"])
            else { continue }
            let resetsAt: Date?
            if let ts = JSONNum.double(w["reset_at"]) {
                resetsAt = Date(timeIntervalSince1970: ts)
            } else if let after = JSONNum.double(w["reset_after_seconds"]) {
                resetsAt = fetchedAt.addingTimeInterval(after)
            } else {
                resetsAt = nil
            }
            windows.append(WindowSnapshot(
                kind: kind,
                utilization: used,
                resetsAt: resetsAt,
                windowSeconds: JSONNum.double(w["limit_window_seconds"]),
                fetchedAt: fetchedAt
            ))
        }
        guard !windows.isEmpty else {
            throw ProviderError.parse("no rate limit windows in response")
        }
        return windows
    }
}
