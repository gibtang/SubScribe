import Foundation

/// Stored sign-ins for GPT accounts that are not the CLI's current login.
/// A snapshot is a full copy of auth.json at capture time; SubScribe refreshes
/// its tokens itself (nothing else uses that grant). The account the CLI is
/// currently signed in with is never refreshed here — the CLI owns it.
public struct CodexAccountSnapshot: Codable {
    public let accountID: String
    public let email: String?
    public let plan: String?
    var authJSON: String

    public var label: String {
        let who = email ?? String(accountID.prefix(8))
        return plan.map { "\(who) (\($0))" } ?? who
    }
}

public enum CodexAccountStore {
    static let registryKey = "subscribe.codex.snapshots"

    static func service(_ accountID: String) -> String {
        "SubScribe-codex-account-\(accountID)"
    }

    /// Snapshot registry (ids only); payloads live in the Keychain.
    public static func list() -> [CodexAccountSnapshot] {
        let ids = UserDefaults.standard.stringArray(forKey: registryKey) ?? []
        return ids.compactMap { id in
            guard let data = try? Keychain.read(service: service(id)) else { return nil }
            return try? JSONDecoder().decode(CodexAccountSnapshot.self, from: data)
        }
    }

    public static func find(_ accountID: String) -> CodexAccountSnapshot? {
        list().first { $0.accountID == accountID }
    }

    /// Captures the CLI's current sign-in as a tracked snapshot. Returns the
    /// snapshot, or nil if the CLI is signed out / nothing new to capture.
    @discardableResult
    public static func capture() -> CodexAccountSnapshot? {
        guard let auth = CodexAuth.load(),
              let idToken = auth.idToken,
              let claims = JWT.payload(idToken),
              let sub = claims["sub"] as? String
        else { return nil }
        let openaiAuth = claims["https://api.openai.com/auth"] as? [String: Any]
        guard let json = try? JSONSerialization.data(withJSONObject: auth.raw) else { return nil }
        let snapshot = CodexAccountSnapshot(
            accountID: sub,
            email: claims["email"] as? String,
            plan: openaiAuth?["chatgpt_plan_type"] as? String,
            authJSON: String(decoding: json, as: UTF8.self)
        )
        save(snapshot)
        return snapshot
    }

    public static func remove(_ accountID: String) {
        var ids = UserDefaults.standard.stringArray(forKey: registryKey) ?? []
        ids.removeAll { $0 == accountID }
        UserDefaults.standard.set(ids, forKey: registryKey)
    }

    static func save(_ snapshot: CodexAccountSnapshot) {
        var ids = UserDefaults.standard.stringArray(forKey: registryKey) ?? []
        if !ids.contains(snapshot.accountID) {
            ids.append(snapshot.accountID)
            UserDefaults.standard.set(ids, forKey: registryKey)
        }
        if let data = try? JSONEncoder().encode(snapshot) {
            _ = Keychain.write(service: service(snapshot.accountID), data: data)
        }
    }

    /// Rebuilds a CodexAuth from the stored auth.json copy.
    static func auth(for snapshot: CodexAccountSnapshot) -> CodexAuth? {
        guard let data = snapshot.authJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let access = tokens["access_token"] as? String, !access.isEmpty
        else { return nil }
        return CodexAuth(
            accessToken: access,
            accountID: tokens["account_id"] as? String,
            refreshToken: tokens["refresh_token"] as? String,
            idToken: tokens["id_token"] as? String,
            fileURL: CodexAuth.authFileURL,
            raw: root
        )
    }

    /// Persists refreshed tokens back into the snapshot (never auth.json).
    static func updateTokens(_ accountID: String, access: String, refresh: String?, idToken: String?) {
        guard var snapshot = find(accountID),
              let data = snapshot.authJSON.data(using: .utf8),
              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        var tokens = (root["tokens"] as? [String: Any]) ?? [:]
        tokens["access_token"] = access
        if let refresh { tokens["refresh_token"] = refresh }
        if let idToken { tokens["id_token"] = idToken }
        root["tokens"] = tokens
        if let json = try? JSONSerialization.data(withJSONObject: root) {
            snapshot.authJSON = String(decoding: json, as: UTF8.self)
            save(snapshot)
        }
    }

    /// True when the account id is the one the CLI is signed in with right now.
    public static func isLiveAccount(_ accountID: String) -> Bool {
        guard let idToken = CodexAuth.load()?.idToken,
              let sub = JWT.payload(idToken)?["sub"] as? String
        else { return false }
        return sub == accountID
    }
}

/// One tracked GPT account that is not the CLI's current login.
public actor CodexSnapshotUsageSource: ProviderSource {
    public let id: String
    public let name: String
    let accountID: String

    public init(snapshot: CodexAccountSnapshot) {
        accountID = snapshot.accountID
        id = "codex.\(snapshot.accountID)"
        name = "Codex · \(snapshot.label)"
    }

    public func accountIdentity() async -> AccountIdentity? {
        guard let snapshot = CodexAccountStore.find(accountID) else { return nil }
        return AccountIdentity(email: snapshot.email, plan: snapshot.plan)
    }

    public func fetch() async throws -> [WindowSnapshot] {
        guard let snapshot = CodexAccountStore.find(accountID),
              let auth = CodexAccountStore.auth(for: snapshot)
        else { throw ProviderError.signedOut }
        var resp = try await CodexUsageSource.requestUsage(auth)
        if resp.status == 401 {
            // Never renew the CLI's own grant — only grants nothing else uses.
            guard !CodexAccountStore.isLiveAccount(accountID),
                  let refreshed = try? await CodexUsageSource.refreshTokens(auth)
            else {
                throw ProviderError.credential("token expired — sign in to this account in Codex once to renew")
            }
            CodexAccountStore.updateTokens(
                accountID,
                access: refreshed.accessToken,
                refresh: refreshed.refreshToken,
                idToken: refreshed.idToken
            )
            resp = try await CodexUsageSource.requestUsage(refreshed)
        }
        guard resp.status == 200 else {
            if resp.status == 429 {
                throw ProviderError.rateLimited(retryAfter: SimpleHTTP.retryAfter(resp.headers))
            }
            throw ProviderError.http(resp.status, resp.bodySnippet)
        }
        return try CodexUsageSource.parseUsage(resp.data, fetchedAt: Date())
    }
}
