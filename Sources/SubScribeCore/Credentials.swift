import Foundation
import Security

enum KeychainError: Error, Sendable {
    case notFound
    case status(OSStatus)
}

enum Keychain {
    /// Reads the raw data of a login-keychain generic password item.
    /// Throws notFound (provider signed out) vs status (denied / inaccessible).
    /// In development (SecretStore) reads come from the file; a first-ever
    /// read falls through to the real Keychain once, then is cached.
    static func read(service: String) throws -> Data {
        if let cached = SecretStore.cached(service: service) {
            return cached
        }
        let data = try keychainRead(service: service)
        SecretStore.cache(service: service, data: data)
        return data
    }

    /// Updates the item's data in place; adds it if missing.
    /// In development the item is (re)written to the file instead.
    static func write(service: String, data: Data) -> Bool {
        if SecretStore.fileBacked {
            SecretStore.store(service: service, data: data)
            return true
        }
        return keychainWrite(service: service, data: data)
    }

    private static func keychainRead(service: String) throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { throw KeychainError.notFound }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        guard let data = item as? Data else { throw KeychainError.status(errSecParam) }
        return data
    }

    /// Deletes the item (or its dev-file copy) if present.
    static func delete(service: String) {
        if SecretStore.fileBacked {
            SecretStore.remove(service: service)
            return
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
    }
    private static func keychainWrite(service: String, data: Data) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return false
    }
}

/// Structure-only views of credential blobs — key names, types, lengths; never values.
public enum ClaudeCredentialInspector {
    public static func keychainShape(service: String = "Claude Code-credentials") -> String? {
        guard let raw = try? Keychain.read(service: service) else { return nil }
        return shape(of: raw)
    }

    /// Raw bytes for diagnostic flows; callers must never print them.
    public static func readRaw(service: String) -> Data? {
        try? Keychain.read(service: service)
    }

    public static func shape(of raw: Data) -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: raw) else {
            let prefix = String(data: raw.prefix(12), encoding: .utf8) ?? "?"
            return "not JSON; length=\(raw.count); prefix=\(prefix)…"
        }
        func walk(_ value: Any, depth: Int) -> String {
            let pad = String(repeating: "  ", count: depth)
            if let dict = value as? [String: Any] {
                let rows = dict
                    .sorted { $0.key < $1.key }
                    .map { "\(pad)  \($0.key): \(walk($0.value, depth: depth + 1))" }
                    .joined(separator: ",\n")
                return "{\n\(rows)\n\(pad)}"
            }
            if let array = value as? [Any] { return "[\(array.count) items]" }
            if let string = value as? String { return "str[\(string.count)]" }
            if value is NSNumber { return "number" }
            return String(describing: type(of: value))
        }
        return walk(obj, depth: 0)
    }
}

struct CodexAuth {
    let accessToken: String
    let accountID: String?
    let refreshToken: String?
    let idToken: String?
    let fileURL: URL
    let raw: [String: Any]

    static var authFileURL: URL {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        return home.appendingPathComponent("auth.json")
    }

    static func load() -> CodexAuth? {
        let url = authFileURL
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let access = tokens["access_token"] as? String, !access.isEmpty
        else { return nil }
        return CodexAuth(
            accessToken: access,
            accountID: tokens["account_id"] as? String,
            refreshToken: tokens["refresh_token"] as? String,
            idToken: tokens["id_token"] as? String,
            fileURL: url,
            raw: root
        )
    }

    /// Rewrites auth.json preserving all unrelated keys. Atomic, mode 600.
    func persist(access: String, refresh: String?, idToken: String?) {
        var root = raw
        var tokens = (root["tokens"] as? [String: Any]) ?? [:]
        tokens["access_token"] = access
        if let refresh { tokens["refresh_token"] = refresh }
        if let idToken { tokens["id_token"] = idToken }
        root["tokens"] = tokens
        let stamp: String = {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime]
            return f.string(from: Date())
        }()
        root["last_refresh"] = stamp
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else { return }
        do {
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // Persisting refreshed tokens is best-effort; the fetch itself already succeeded.
        }
    }
}

/// Claude Code's OAuth credential JSON (Keychain value or legacy file shape).
struct ClaudeCred {
    let accessToken: String
    let refreshToken: String?
    let expiresAtMs: Double?

    init?(raw: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return nil }
        let oauth = (obj["claudeAiOauth"] as? [String: Any]) ?? obj
        guard let access = oauth["accessToken"] as? String, !access.isEmpty else { return nil }
        self.accessToken = access
        self.refreshToken = oauth["refreshToken"] as? String
        self.expiresAtMs = (oauth["expiresAt"] as? NSNumber)?.doubleValue
    }

    /// True when within 2 minutes of expiry (or already past it).
    var isExpired: Bool {
        guard let ms = expiresAtMs else { return false }
        return Date().timeIntervalSince1970 * 1000 >= ms - 120_000
    }

    /// Preserves every unrelated field; supports both wrapper and flat shapes.
    static func updatedRaw(_ raw: Data, access: String, refresh: String, expiresAtMs: Double) -> Data {
        var obj = (try? JSONSerialization.jsonObject(with: raw) as? [String: Any]) ?? [:]
        let target: [String] = obj["claudeAiOauth"] is [String: Any] ? ["claudeAiOauth"] : []
        var dict = target.first.flatMap { obj[$0] as? [String: Any] } ?? obj
        dict["accessToken"] = access
        dict["refreshToken"] = refresh
        dict["expiresAt"] = expiresAtMs
        if let key = target.first {
            obj[key] = dict
        } else {
            obj = dict
        }
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])) ?? raw
    }
}

enum ISODate {
    /// Parses ISO-8601 timestamps with or without fractional seconds (up to 6 digits).
    static func parse(_ string: String) -> Date? {
        var text = string
        // ISO8601DateFormatter chokes on >3 fractional digits; trim to 3.
        if let range = text.range(of: #"(\.\d{3})\d+"#, options: .regularExpression) {
            let match = String(text[range])
            text = text.replacingOccurrences(of: match, with: String(match.prefix(4)))
        }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = frac.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}

enum JSONNum {
    static func double(_ value: Any?) -> Double? {
        guard let value else { return nil }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }
}
