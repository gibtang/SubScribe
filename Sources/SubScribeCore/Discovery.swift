import Foundation
import Security

/// Base64url JWT payload decoding — claims only, no verification needed
/// (the claims came from a provider we authenticated against).
public enum JWT {
    public static func payload(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var base64 = parts[1].replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

extension Keychain {
    /// Existence check via attributes only — copying no secret data, so macOS
    /// never shows an access prompt. Safe for discovery scans.
    public static func exists(service: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    enum SafeStorageRead {
        case password(Data)
        case refused
        case missing
    }

    /// Reads a browser's "<Name> Safe Storage" item. Non-interactive reads
    /// fail fast instead of prompting; interactive ones let macOS ask once.
    static func readSafeStorage(service: String, interactive: Bool) -> SafeStorageRead {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
        ]
        if !interactive {
            query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            return .password(data)
        }
        if status == errSecItemNotFound { return .missing }
        return .refused
    }

    /// Generic-password services with the given prefix, attributes only.
    public static func services(prefix: String) -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: prefix,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: 50,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let attrs = item as? [[String: Any]]
        else { return [] }
        return attrs.compactMap { $0[kSecAttrService as String] as? String }
    }
}

/// Prompt-free first-run detection of signed-in tools (QuotaBar-style welcome).
public enum Discovery {
    public struct Finding: Sendable, Equatable, Identifiable {
        public let id: String
        public let present: Bool
        public let hint: String

        public init(id: String, present: Bool, hint: String) {
            self.id = id
            self.present = present
            self.hint = hint
        }
    }

    public static let claudeService = "Claude Code-credentials"

    /// Every Claude sign-in on this Mac: the default item plus any additional
    /// `CLAUDE_CONFIG_DIR` items sharing the name prefix (attributes only).
    public static func claudeServices() -> [String] {
        var found = Keychain.services(prefix: claudeService)
        if Keychain.exists(service: claudeService), !found.contains(claudeService) {
            found.insert(claudeService, at: 0)
        }
        return found.filter { $0 == claudeService } + found.filter { $0 != claudeService }
    }

    public static func scan() -> [Finding] {
        let claude = claudeServices().contains(claudeService)
            || Keychain.exists(service: "Claude Code")
            || FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.claude.json")
        let codex = FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.codex/auth.json")
        let zai = Keychain.exists(service: ZaiKeyStore.service)
            || Keychain.exists(service: "Usager-zai-api-key")
        return [
            Finding(id: "claude", present: claude, hint: "Claude Code"),
            Finding(id: "codex", present: codex, hint: "Codex"),
            Finding(id: "zai", present: zai, hint: "Z.ai"),
        ]
    }
}
