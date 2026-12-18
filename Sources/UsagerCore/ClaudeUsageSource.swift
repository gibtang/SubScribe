import Foundation

/// One-shot wire diagnostics; never prints credential values.
public enum ClaudeDiagnostics {
    /// 1-token ping to /v1/messages; prints every anthropic-ratelimit-* response header.
    public static func unifiedHeaderTest() async -> String {
        guard let raw = ClaudeCredentialInspector.readRaw(service: "Claude Code"),
              let key = String(data: raw, encoding: .utf8)
        else { return "cannot read 'Claude Code' keychain item" }
        do {
            let body = try JSONSerialization.data(withJSONObject: [
                "model": "claude-haiku-4-5",
                "max_tokens": 1,
                "messages": [["role": "user", "content": "hi"]],
            ])
            let resp = try await SimpleHTTP.request(
                method: "POST",
                url: URL(string: "https://api.anthropic.com/v1/messages")!,
                headers: [
                    "Authorization": "Bearer \(key)",
                    "anthropic-version": "2023-06-01",
                    "Content-Type": "application/json",
                    "Accept": "application/json",
                ],
                body: body
            )
            let lines = resp.headers
                .filter { $0.key.hasPrefix("anthropic-ratelimit") || $0.key == "retry-after" }
                .sorted { $0.key < $1.key }
                .map { "\($0.key): \($0.value)" }
            var out = "status \(resp.status)\n" + (lines.isEmpty ? "(no anthropic-ratelimit-* headers)" : lines.joined(separator: "\n"))
            if resp.status != 200 {
                out += "\n\(resp.bodySnippet)"
            }
            return out
        } catch {
            return "transport error: \(error)"
        }
    }
    /// Raw OAuth usage payload (utilization/resets values only; never the token).
    public static func oauthUsageRaw() async -> String {
        guard let raw = try? Keychain.read(service: "Claude Code-credentials"),
              let cred = ClaudeCred(raw: raw)
        else { return "no oauth credentials in 'Claude Code-credentials'" }
        do {
            let resp = try await SimpleHTTP.request(
                method: "GET",
                url: URL(string: "https://api.anthropic.com/api/oauth/usage")!,
                headers: [
                    "Authorization": "Bearer \(cred.accessToken)",
                    "anthropic-beta": "oauth-2025-04-20",
                    "Accept": "application/json",
                ]
            )
            return "status \(resp.status)\n" + String(decoding: resp.data, as: UTF8.self).prefix(900)
        } catch {
            return "transport error: \(error)"
        }
    }

    /// Tests the OAuth usage endpoint with the login-managed key.
    public static func usageTest() async -> String {
        guard let raw = ClaudeCredentialInspector.readRaw(service: "Claude Code"),
              let key = String(data: raw, encoding: .utf8)
        else { return "cannot read 'Claude Code' keychain item" }
        do {
            let resp = try await SimpleHTTP.request(
                method: "GET",
                url: URL(string: "https://api.anthropic.com/api/oauth/usage")!,
                headers: [
                    "Authorization": "Bearer \(key)",
                    "anthropic-beta": "oauth-2025-04-20",
                    "Accept": "application/json",
                ]
            )
            return resp.status == 200
                ? "status \(resp.status)\n\(ClaudeCredentialInspector.shape(of: resp.data))"
                : "status \(resp.status)\n\(resp.bodySnippet)"
        } catch {
            return "transport error: \(error)"
        }
    }
}

/// Claude usage via Anthropic's OAuth usage endpoint, token from the macOS Keychain.
public actor ClaudeUsageSource: ProviderSource {
    public let id = "claude"
    public let name = "Claude"

    private let keychainService = "Claude Code-credentials"
    /// Newer CLI versions store a login-managed API key (sk-ant-api03…) here.
    private let managedKeyService = "Claude Code"
    private let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    private let tokenURL = URL(string: "https://console.anthropic.com/v1/oauth/token")!
    /// Claude Code's public OAuth client id (public identifier, not a secret).
    private let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"

    /// Set once the endpoint confirms this credential belongs to an API org:
    /// subscription windows can never exist for it, so stop asking.
    private var apiKeyOrgOnly = false

    private static let apiKeyMessage =
        "Claude Code here is authenticated with an API key (org billing) — it has no 5h/weekly windows. " +
        "Sign in with your claude.ai account in Claude Code to see subscription limits."

    public init() {}

    public func fetch() async throws -> [WindowSnapshot] {
        // 1. Interactive OAuth login (claude.ai subscription windows).
        if let raw = try? Keychain.read(service: keychainService),
           let cred = ClaudeCred(raw: raw) {
            return try await fetchOAuth(raw: raw, cred: cred)
        }
        // 2. Login-managed API key.
        if let raw = ClaudeCredentialInspector.readRaw(service: managedKeyService),
           let key = String(data: raw, encoding: .utf8), key.hasPrefix("sk-ant-") {
            return try await fetchWithManagedKey(key)
        }
        throw ProviderError.signedOut
    }

    private func fetchOAuth(raw: Data, cred: ClaudeCred) async throws -> [WindowSnapshot] {
        let fresh = try await ensureFresh(raw: raw, cred: cred)
        var resp = try await requestUsage(token: fresh.accessToken)

        if resp.status == 401 {
            // The CLI may have rotated tokens under us, or the token expired mid-flight.
            if let raw2 = try? Keychain.read(service: keychainService),
               let cred2 = ClaudeCred(raw: raw2),
               cred2.accessToken != fresh.accessToken {
                resp = try await requestUsage(token: cred2.accessToken)
            } else if fresh.refreshToken != nil {
                let rotated = try await refresh(raw: raw)
                resp = try await requestUsage(token: rotated.accessToken)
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

    private func fetchWithManagedKey(_ key: String) async throws -> [WindowSnapshot] {
        if apiKeyOrgOnly {
            throw ProviderError.credential(Self.apiKeyMessage)
        }
        let resp = try await requestUsage(token: key)
        switch resp.status {
        case 200:
            return try Self.parseUsage(resp.data, fetchedAt: Date())
        case 429:
            throw ProviderError.rateLimited(retryAfter: SimpleHTTP.retryAfter(resp.headers))
        case 400, 403:
            if resp.bodySnippet.lowercased().contains("not applicable") {
                // Confirmed: API organization — subscription windows don't exist for this credential.
                apiKeyOrgOnly = true
                throw ProviderError.credential(Self.apiKeyMessage)
            }
            if resp.status == 403 {
                throw ProviderError.credential("login-managed key rejected — re-login in Claude Code")
            }
            throw ProviderError.http(resp.status, resp.bodySnippet)
        case 401:
            throw ProviderError.credential("login-managed key rejected — re-login in Claude Code")
        default:
            throw ProviderError.http(resp.status, resp.bodySnippet)
        }
    }

    /// Refreshes an expired token; on refresh failure falls back to a Keychain copy
    /// rotated by Claude Code itself (refresh tokens are single-use — race recovery).
    private func ensureFresh(raw: Data, cred: ClaudeCred) async throws -> ClaudeCred {
        guard cred.isExpired, cred.refreshToken != nil else { return cred }
        do {
            return try await refresh(raw: raw)
        } catch {
            if let raw2 = try? Keychain.read(service: keychainService),
               let cred2 = ClaudeCred(raw: raw2),
               cred2.accessToken != cred.accessToken {
                return cred2
            }
            throw error
        }
    }

    private func refresh(raw: Data) async throws -> ClaudeCred {
        guard let cred = ClaudeCred(raw: raw), let refreshToken = cred.refreshToken else {
            throw ProviderError.signedOut
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": clientID,
        ])
        let resp = try await SimpleHTTP.request(method: "POST", url: tokenURL, headers: [
            "Content-Type": "application/json",
            "Accept": "application/json",
        ], body: body)
        guard resp.status == 200,
              let obj = try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any],
              let access = obj["access_token"] as? String
        else {
            throw ProviderError.http(resp.status, "token refresh failed \(resp.bodySnippet)")
        }
        // Both tokens rotate; persist so Claude Code keeps working with the same item.
        let newRefresh = obj["refresh_token"] as? String ?? refreshToken
        let expiresIn = JSONNum.double(obj["expires_in"]) ?? 3600
        let expiresAtMs = Date().addingTimeInterval(expiresIn).timeIntervalSince1970 * 1000
        let newRaw = ClaudeCred.updatedRaw(raw, access: access, refresh: newRefresh, expiresAtMs: expiresAtMs)
        _ = Keychain.write(service: keychainService, data: newRaw)
        return ClaudeCred(raw: newRaw) ?? cred
    }

    private func requestUsage(token: String) async throws -> HTTPResponse {
        try await SimpleHTTP.request(method: "GET", url: usageURL, headers: [
            "Authorization": "Bearer \(token)",
            "anthropic-beta": "oauth-2025-04-20",
            "Accept": "application/json",
            "User-Agent": "claude-cli/2.1.207 (external, cli)",
        ])
    }

    static func parseUsage(_ data: Data, fetchedAt: Date) throws -> [WindowSnapshot] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProviderError.parse("usage response is not JSON")
        }
        var windows: [WindowSnapshot] = []
        if let five = obj["five_hour"] as? [String: Any], let u = JSONNum.double(five["utilization"]) {
            windows.append(WindowSnapshot(
                kind: .session,
                utilization: u,
                resetsAt: (five["resets_at"] as? String).flatMap { ISODate.parse($0) },
                windowSeconds: 5 * 3600,
                fetchedAt: fetchedAt
            ))
        }
        if let seven = obj["seven_day"] as? [String: Any], let u = JSONNum.double(seven["utilization"]) {
            windows.append(WindowSnapshot(
                kind: .weekly,
                utilization: u,
                resetsAt: (seven["resets_at"] as? String).flatMap { ISODate.parse($0) },
                windowSeconds: 7 * 86400,
                fetchedAt: fetchedAt
            ))
        }
        guard !windows.isEmpty else {
            throw ProviderError.parse("no usage windows in response")
        }
        return windows
    }
}
